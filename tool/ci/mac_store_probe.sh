#!/bin/bash
# One-off probe of the Mac App Store package on GitHub's Mac (KAP-973), run by
# mac.yml on kapy973/mac-store-probe only; never merged.
#
# 1. packaging/release.sh mac-store-unsigned: Xcode builds Release-AppStore
#    and mac_store_check.py checks the .pkg.
# 2. The .pkg is installed into /Applications and the app started from it,
#    signed ad hoc without keychain-access-groups, which an ad hoc signature
#    can't carry (AMFI kills such an app); keychain needs the signed export.
# 3. It must start in its own container, then start again over a library
#    seeded with one note, and show it. Screenshots, the container and every
#    sandbox denial for the app go to build/screenshots.
set -uo pipefail
out="$PWD/build/screenshots"
mkdir -p "$out"
step() { echo "STOREPROBE $*"; }

FLUTTER="$(command -v flutter)"
export FLUTTER
if ! packaging/release.sh mac-store-unsigned 2>&1 | tee "$out/release.log"; then
  step "build or check FAILED"
  exit 1
fi
grep -E "Release-AppStore|ARCHIVE SUCCEEDED|passes|refused" "$out/release.log" | sort -u | head -20 | sed 's/^/STOREPROBE build: /'
pkg="$(ls build/release/KapyNotes-*-macappstore-unsigned.pkg)"
step "pkg $pkg $(du -h "$pkg" | cut -f1)"
pkgutil --payload-files "$pkg" | grep -E "Sparkle|KapyToolRunner" && step "pkg carries Sparkle or the helper"

sudo installer -pkg "$pkg" -target / || { step "install FAILED"; exit 1; }
app="/Applications/Kapy Notes.app"
step "installed $(defaults read "$app/Contents/Info" CFBundleShortVersionString) $(defaults read "$app/Contents/Info" CFBundleIdentifier)"
step "Info.plist SU keys: $(plutil -p "$app/Contents/Info.plist" | grep -c '"SU')"
ls "$app/Contents/Frameworks" | sed 's/^/STOREPROBE framework: /'
ls "$app/Contents/XPCServices" 2>/dev/null | sed 's/^/STOREPROBE xpc: /'

ents="$(mktemp -d)/launch.entitlements"
/usr/libexec/PlistBuddy -x -c "Print" macos/Runner/AppStore.entitlements > "$ents"
/usr/libexec/PlistBuddy -c "Delete :keychain-access-groups" "$ents"
sudo codesign --force --sign - --timestamp=none --entitlements "$ents" "$app"
codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -p - | sed 's/^/STOREPROBE launch entitlement: /'

container="$HOME/Library/Containers/com.kapybara.kapynotes"
support="$container/Data/Library/Application Support/com.kapybara.kapynotes"
start="$(date '+%Y-%m-%d %H:%M:%S')"
[[ -d "$container" ]] && step "container already there before the first launch"

launch() {
  local name="$1"
  open "$app"
  for _ in $(seq 1 60); do pgrep -x "Kapy Notes" >/dev/null && break; sleep 1; done
  sleep 20
  if pgrep -x "Kapy Notes" >/dev/null; then
    step "$name running pid $(pgrep -x 'Kapy Notes')"
  else
    step "$name NOT RUNNING"
  fi
  screencapture -x "$out/store-$name.png" && step "$name screenshot store-$name.png"
}

quit() {
  osascript -e 'tell application id "com.kapybara.kapynotes" to quit' >/dev/null 2>&1
  for _ in $(seq 1 20); do pgrep -x "Kapy Notes" >/dev/null || break; sleep 1; done
  pkill -x "Kapy Notes" 2>/dev/null
  sleep 2
}

launch first
step "container exists: $([[ -d "$container" ]] && echo yes || echo no)"
ls "$support" 2>/dev/null | sed 's/^/STOREPROBE support file: /'
quit

now="$(($(date +%s) * 1000))"
cat > "$support/kapy-notes.json" <<JSON
{"onboarding.v1": 1, "setup.v1": true,
 "notes.v2": {"notes": [{"id": "store-probe", "body": "Opened from the Mac App Store package\nThis note was written into the sandbox container before launch.", "createdAt": $now, "updatedAt": $now}], "tombstones": []}}
JSON
launch second
step "library after the second launch holds the probe note: $(grep -c 'Opened from the Mac App Store package' "$support/kapy-notes.json")"
quit

log show --style compact --start "$start" --predicate 'eventMessage CONTAINS "Sandbox: Kapy Notes" OR (process == "kernel" AND eventMessage CONTAINS "Kapy Notes" AND eventMessage CONTAINS "deny")' \
  > "$out/sandbox-denials.txt" 2>&1
step "sandbox denials: $(grep -c 'deny' "$out/sandbox-denials.txt")"
grep -o 'deny([0-9]*) [a-z-]* .*' "$out/sandbox-denials.txt" | sed -E 's/[0-9]{3,}/N/g' | sort | uniq -c | sort -rn | head -40 | sed 's/^/STOREPROBE denial: /'
log show --style compact --start "$start" --predicate 'process == "Kapy Notes" AND eventMessage CONTAINS "KapyNotes:"' \
  2>/dev/null | tail -60 > "$out/app-log.txt"
sed 's/^/STOREPROBE app: /' "$out/app-log.txt" | tail -40
exit 0
