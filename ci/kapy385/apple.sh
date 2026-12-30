#!/bin/bash
# KAPY-385 one-off: the new icon where the Mac and the iPhone show it. Pictures
# only; it fails nothing. Run from the repository root on the xcode-27 runner,
# after flutter pub get.
set +e -uo pipefail
O="$GITHUB_WORKSPACE/out"; mkdir -p "$O"
exec > >(tee "$O/apple-run.txt") 2>&1
step() { echo; echo "==> $*"; }
within() { perl -e 'alarm shift; exec @ARGV' "$@"; }
shot() { sleep 1; if within 15 screencapture -x "$O/$1.png"; then echo "picture: $1.png"; else echo "no picture: $1"; fi; }
osa() { within 15 osascript -e "$1" 2>&1; }

step "The Mac"
sw_vers; uname -m; system_profiler SPDisplaysDataType 2>/dev/null | grep -iE "resolution|retina" | head -4

step "Letting the runner take pictures and drive Finder (KAPY-116's grants)"
now=$(date +%s); grants=""
for client in /bin/bash /usr/bin/osascript /usr/sbin/screencapture /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner; do
  for svc in kTCCServiceAccessibility kTCCServiceScreenCapture; do
    grants+="INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('$svc', '$client', 1, 2, 3, 1, 0, 'UNUSED', 0, $now);"
  done
done
for target in com.apple.systemevents com.apple.finder; do
  if [ $target = com.apple.finder ]; then app=/System/Library/CoreServices/Finder.app; else app='/System/Library/CoreServices/System Events.app'; fi
  req=$(mktemp); codesign -d -r- "$app" 2>/dev/null | sed -n 's/^designated => //p' | csreq -r- -b "$req"; id=$(xxd -p "$req" | tr -d '\n')
  for client in /bin/bash /usr/bin/osascript /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner; do
    grants+="INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, indirect_object_code_identity, flags, last_modified) VALUES ('kTCCServiceAppleEvents', '$client', 1, 2, 3, 1, 0, '$target', X'$id', 0, $now);"
  done
done
user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
[ -f "$user_db" ] && sqlite3 "$user_db" "$grants" && echo "granted (user)"
sudo sqlite3 '/Library/Application Support/com.apple.TCC/TCC.db' "$grants" && echo "granted"
launchctl kickstart -k "gui/$(id -u)/com.apple.tccd" 2>/dev/null || true
sudo killall tccd 2>/dev/null || true
sleep 2

step "An iPhone, booting while the Mac app builds"
ios=$(xcrun simctl list -j runtimes available | jq -c '[.runtimes[] | select(.platform == "iOS")] | sort_by(.version | split(".") | map(tonumber)) | last')
rt=$(jq -r '.identifier' <<<"$ios")
dt=$(jq -r '[.supportedDeviceTypes[] | select(.productFamily == "iPhone") | .identifier | select(test("iPhone-[0-9]+$"))] | last' <<<"$ios")
udid=$(xcrun simctl create kapy385-shots "$dt" "$rt")
echo "iPhone $udid ($dt, $rt)"
[ -n "$udid" ] || { xcrun simctl list runtimes; echo "no iPhone simulator"; exit 0; }
xcrun simctl boot "$udid" >/dev/null 2>&1 &

if [ "${KAPY385_SKIP_MAC:-}" != 1 ]; then
step "The Mac app"
bash tool/ci/gemma_natives.sh
within 1500 flutter build macos --debug --no-pub --dart-define=KAPYNOTES_SYNC=false
app="/Applications/Kapy Notes.app"
rm -rf "$app"; cp -R "build/macos/Build/Products/Debug/Kapy Notes.app" /Applications/ && echo "copied to $app"
plutil -p "$app/Contents/Info.plist" | grep -E "CFBundleIcon|CFBundleShortVersion"

finder() {
  local tag=$1
  osa 'tell application "Finder"
    activate
    close every window
    set w to make new Finder window to folder "Applications" of startup disk
    set current view of w to icon view
    set icon size of icon view options of w to 128
    set bounds of w to {60, 80, 1060, 700}
    reveal (POSIX file "/Applications/Kapy Notes.app" as alias)
    select (POSIX file "/Applications/Kapy Notes.app" as alias)
  end tell'
  sleep 3; shot "mac-$tag-2-finder-icons"
  osa 'tell application "Finder" to set current view of front window to list view'
  osa 'tell application "Finder" to reveal (POSIX file "/Applications/Kapy Notes.app" as alias)'
  sleep 3; shot "mac-$tag-3-finder-list"
  osa 'tell application "Finder" to close every window'
}

for tag in light dark; do
  step "$tag"
  dark=false; [ $tag = dark ] && dark=true
  osa "tell application \"System Events\" to tell appearance preferences to set dark mode to $dark"
  sleep 3
  open "$app"; sleep 25
  pgrep -fl "Kapy Notes.app" | head -2
  shot "mac-$tag-1-screen"
  finder "$tag"
  osa 'tell application "System Events" to set frontmost of process "Kapy Notes" to true'
  sleep 2; shot "mac-$tag-4-app-front"
  osa 'tell application "System Events" to tell process "Kapy Notes" to get name of every menu bar item of menu bar 2'
  pkill -f "Kapy Notes.app/Contents/MacOS"; sleep 3
done
osa 'tell application "System Events" to tell appearance preferences to set dark mode to false'
fi

step "The iPhone app"
xcrun simctl bootstatus "$udid" -b
bash tool/ci/gemma_natives.sh ios_sim_arm64
within 1500 flutter build ios --simulator --debug --no-pub --dart-define=KAPYNOTES_SYNC=false
xcrun simctl install "$udid" build/ios/iphonesimulator/Runner.app && echo installed
xcrun simctl ui "$udid" appearance light
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3
sleep 5
xcrun simctl io "$udid" screenshot "$O/ios-0-first-page.png"

step "SpringBoard's icon looks, through a UI test"
within 600 brew install xcodegen >/dev/null 2>&1; xcodegen --version
( cd ci/kapy385/ios && xcodegen generate && TEST_RUNNER_OUT="$O" within 1500 xcodebuild test -project IconLooks.xcodeproj -scheme IconLooks -destination "id=$udid" -resultBundlePath "$RUNNER_TEMP/looks.xcresult" 2>&1 | grep -E "KAPY385|error:|Test Case|passed|failed|\*\*" | head -200 )
xcrun simctl io "$udid" screenshot "$O/ios-9-last.png"
mkdir -p "$O/xcresult" && xcrun xcresulttool export attachments --path "$RUNNER_TEMP/looks.xcresult" --output-path "$O/xcresult" 2>&1 | tail -3
xcrun simctl shutdown "$udid"
ls -la "$O"
exit 0
