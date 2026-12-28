#!/bin/bash
# One-off, never merged (KAP-973): the one signed Mac App Store export, with
# nothing uploaded. Run by mac.yml on release/kap973-mac-store-signed only.
#
# 1. Lists the account's certificates, Mac profiles and bundle id (GET only)
#    and stops before building if a certificate type the export needs is full.
# 2. packaging/release.sh mac-store: the Release-AppStore archive, exported
#    with the App Store Connect key the way the iPhone release is (cloud
#    signing, -allowProvisioningUpdates), then packaging/mac_store_check.py.
# 3. Lists again and prints what the export made.
# 4. Reads the signed package: installer signature, app signature, the
#    embedded profile, the entitlements.
# 5. Installs it and tries to start it, to record what a Store-signed copy
#    does outside the App Store and TestFlight.
#
# The repository is public and so is the uploaded folder: build/screenshots
# holds only the screenshot and the STORESIGN lines. Xcode's own output, which
# carries the Dart defines (client IDs) and the key's ID, stays in RUNNER_TEMP.
set -uo pipefail

out=build/screenshots
mkdir -p "$out"
log="$RUNNER_TEMP/release.log"
private='DART_DEFINES|authenticationKey|KAPYNOTES_|CLIENT_SECRET|CLIENT_ID|AuthKey_|ASC_|XCODE_AUTH'
clean() { grep -avE "$private"; }
step() { echo "STORESIGN $*"; }
list=(python3 tool/ci/mac_store_signing.py)

"${list[@]}" list "$RUNNER_TEMP/signing-before.json" --stop-if-full
code=$?
if [[ $code -ne 0 ]]; then
  step "listing stopped the run (exit $code)"
  exit 1
fi

FLUTTER="$(command -v flutter)"
export FLUTTER
if ! packaging/release.sh mac-store > "$log" 2>&1; then
  clean < "$log" | grep -aE "error:|Error|failed|FAILED|certificate|profile|provision" | grep -av "^\s*/" | tail -60 | sed 's/^/STORESIGN build: /'
  step "build, export or check FAILED"
  "${list[@]}" list "$RUNNER_TEMP/signing-after.json" > /dev/null && "${list[@]}" diff "$RUNNER_TEMP/signing-before.json" "$RUNNER_TEMP/signing-after.json"
  exit 1
fi
clean < "$log" | grep -aE "ARCHIVE SUCCEEDED|EXPORT SUCCEEDED|Mac App Store package passes|not uploaded|Exported " | sed 's/^/STORESIGN build: /'

"${list[@]}" list "$RUNNER_TEMP/signing-after.json" | grep -E "count |Mac profiles" | sed 's/^STORESIGN /STORESIGN after: /'
"${list[@]}" diff "$RUNNER_TEMP/signing-before.json" "$RUNNER_TEMP/signing-after.json"

pkg="$(ls build/release/KapyNotes-*-macappstore.pkg)"
step "pkg $pkg $(du -h "$pkg" | cut -f1)"
pkgutil --check-signature "$pkg" | sed 's/^/STORESIGN installer signature: /'
step "check: $(python3 packaging/mac_store_check.py "$pkg" 2>&1 | tail -1)"

app="build/release/macappstore/Kapy Notes.app"
[[ -d "$app" ]] || { x="$RUNNER_TEMP/x"; rm -rf "$x"; pkgutil --expand-full "$pkg" "$x"; app="$(find "$x" -maxdepth 5 -name 'Kapy Notes.app' | head -1)"; }
codesign -dvv "$app" 2>&1 | grep -E "^(Identifier|Authority|TeamIdentifier|Format)=" | sed 's/^/STORESIGN app signature: /'
codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -p - | sed 's/^/STORESIGN signed entitlement: /'
profile="$app/Contents/embedded.provisionprofile"
if [[ -f "$profile" ]]; then
  security cms -D -i "$profile" > "$RUNNER_TEMP/profile.plist" 2>/dev/null
  for key in Name UUID TeamIdentifier CreationDate ExpirationDate Platform ProvisionsAllDevices; do
    step "embedded profile $key: $(/usr/libexec/PlistBuddy -c "Print :$key" "$RUNNER_TEMP/profile.plist" 2>/dev/null | tr '\n' ' ')"
  done
  step "embedded profile devices: $(/usr/libexec/PlistBuddy -c 'Print :ProvisionedDevices' "$RUNNER_TEMP/profile.plist" 2>/dev/null | grep -c '^ ')"
  /usr/libexec/PlistBuddy -c 'Print :Entitlements' "$RUNNER_TEMP/profile.plist" | sed 's/^/STORESIGN profile entitlement: /'
else
  step "embedded profile: none"
fi

sudo installer -pkg "$pkg" -target / > "$RUNNER_TEMP/install.log" 2>&1 && step "installed $(defaults read "/Applications/Kapy Notes.app/Contents/Info" CFBundleShortVersionString) $(defaults read "/Applications/Kapy Notes.app/Contents/Info" CFBundleIdentifier)" || step "install FAILED: $(clean < "$RUNNER_TEMP/install.log" | tail -3)"
spctl -a -vv "/Applications/Kapy Notes.app" 2>&1 | sed 's/^/STORESIGN gatekeeper: /'
start="$(date '+%Y-%m-%d %H:%M:%S')"
open "/Applications/Kapy Notes.app" 2>&1 | sed 's/^/STORESIGN open: /'
sleep 25
if pgrep -x "Kapy Notes" >/dev/null; then step "launch running pid $(pgrep -x 'Kapy Notes')"; else step "launch NOT RUNNING"; fi
screencapture -x "$out/store-signed.png" && step "screenshot store-signed.png"
log show --style compact --start "$start" --predicate '(process == "amfid" OR process == "kernel" OR process == "taskgated" OR process == "syspolicyd" OR process == "launchd") AND eventMessage CONTAINS[c] "Kapy"' \
  > "$RUNNER_TEMP/launch-log.txt" 2>&1
clean < "$RUNNER_TEMP/launch-log.txt" | grep -vE "^Timestamp" | sed -E 's/^[0-9-]+ [0-9:.]+ +//' | sort | uniq -c | sort -rn | head -25 | sed 's/^/STORESIGN launch log: /'
pkill -x "Kapy Notes" 2>/dev/null
ls "$out" | sed 's/^/STORESIGN uploaded file: /'
exit 0
