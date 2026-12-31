#!/bin/bash
# The Mac half of a release check that needs no call: the disk image and its
# window (light, dark), signature, notarization, stapling, Gatekeeper, the first
# open, the icon where macOS shows it, and a voice note with real microphone
# sound: kept, still there after a restart, playing. "look:" lines are the result.
# Env: EXPECT ("1.43.0 (122)"). Run from the workspace, the DMG in dmg/.
set +e -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
O="$PWD/out"; mkdir -p "$O"
exec > >(tee "$O/run.txt") 2>&1
step() { echo; echo "==> $*"; }
line() { echo "look: $*" | tee -a "$GITHUB_STEP_SUMMARY" "$O/results.txt"; }
within() { perl -e 'alarm shift; exec @ARGV' "$@"; }
shot() { sleep 1; within 15 screencapture -x "$O/$1.png" && echo "picture: $1.png" || echo "no picture: $1"; }
osa() { within 8 osascript -e "$1" 2>&1; }
crop() { local x y w h; IFS=', ' read -r x y w h <<< "$2"; if [[ "$x$y$w$h" =~ ^-?[0-9-]+$ ]]; then within 15 screencapture -x -R "$((x - ${3:-0})),$((y - ${3:-0})),$((w + 2 * ${3:-0})),$((h + 2 * ${3:-0}))" "$O/$1.png" && echo "picture: $1.png ($2)"; else echo "no place for $1: $2"; shot "$1"; fi; }
start=$(date '+%Y-%m-%d %H:%M:%S')
for t in wins ax icon; do within 180 xcrun swiftc -O -o /tmp/$t "$here/$t.swift" && echo "$t built" || echo "$t DID NOT BUILD"; done
ax() { within 30 /tmp/ax "$@" 2>&1; }
se() { osa "tell application \"System Events\" to tell process \"Kapy Notes\" to $1"; }
keys() { osa "tell application \"System Events\" to keystroke \"$1\" using {$2}"; }
typed() { osa "tell application \"System Events\" to keystroke \"$1\""; }
code() { osa "tell application \"System Events\" to key code $1"; }
front() { se 'set frontmost to true' >/dev/null; sleep 1; }
pic() { /tmp/ax move 5 760; shot "$1"; }
dark() { osa "tell application \"System Events\" to tell appearance preferences to set dark mode to $1"; sleep 3; }
finder_win() { osa 'tell application "System Events" to tell process "Finder" to get {position, size} of window 1' | tr -d '{}'; }
dock_box() { osa 'tell application "System Events" to tell process "Dock" to get {position, size} of list 1' | tr -d '{}'; }

step "The Mac"
sw_vers; uname -m; spctl --status
spctl --status | grep -qi disabled && { sudo spctl --global-enable 2>&1 || sudo spctl --master-enable 2>&1; spctl --status; }

step "Letting the runner take pictures and click"
now=$(date +%s); grants=""
sea='/System/Library/CoreServices/System Events.app'
req=$(mktemp); codesign -d -r- "$sea" 2>/dev/null | sed -n 's/^designated => //p' | csreq -r- -b "$req"; seid=$(xxd -p "$req" | tr -d '\n')
for client in /bin/bash /usr/bin/osascript /usr/sbin/screencapture /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner; do
  for svc in kTCCServiceAccessibility kTCCServiceScreenCapture; do
    grants+="INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('$svc', '$client', 1, 2, 3, 1, 0, 'UNUSED', 0, $now);"
  done
  grants+="INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, indirect_object_code_identity, flags, last_modified) VALUES ('kTCCServiceAppleEvents', '$client', 1, 2, 3, 1, 0, 'com.apple.systemevents', X'$seid', 0, $now);"
done
user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
[ -f "$user_db" ] && sqlite3 "$user_db" "$grants" && echo "granted (user)"
sudo sqlite3 '/Library/Application Support/com.apple.TCC/TCC.db' "$grants" && echo "granted"
sudo killall tccd 2>/dev/null; sleep 3

step "The disk image"
dmg=$(ls dmg/*.dmg | head -1); ls -l "$dmg"; shasum -a 256 "$dmg"
xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;$(uuidgen)" "$dmg"
line "disk image $(basename "$dmg"): stapler: $(within 60 xcrun stapler validate "$dmg" 2>&1 | tail -1) | $(within 60 spctl --assess --type open --context context:primary-signature -vv "$dmg" 2>&1 | tr '\n' ' ' | cut -c1-200)"

step "The installer window, as a double click opens it"
dark false
within 60 open "$dmg"
vol=""; for i in $(seq 1 40); do vol=$(ls -d /Volumes/Kapy* 2>/dev/null | head -1); [ -n "$vol" ] && break; sleep 1; done
sleep 6; echo "mounted: ${vol:-NOTHING}"; ls -la "$vol"
osa 'tell application "System Events" to tell process "Finder" to set frontmost to true' >/dev/null; sleep 1
echo "Finder's front window: $(osa 'tell application "System Events" to tell process "Finder" to get name of window 1') at $(finder_win)"
shot dmg-light-screen; crop dmg-light "$(finder_win)"
dark true; crop dmg-dark "$(finder_win)"
keys w "command down" >/dev/null; sleep 1; within 20 open "$vol"; sleep 4; crop dmg-dark-reopened "$(finder_win)"
dark false; keys w "command down" >/dev/null

step "To Applications, signature, Gatekeeper"
app="/Applications/Kapy Notes.app"; exe="Kapy Notes"
ditto "$vol/Kapy Notes.app" "$app"; hdiutil detach "$vol" -quiet
xattr -p com.apple.quarantine "$app" >/dev/null 2>&1 || xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;$(uuidgen)" "$app"
pb() { /usr/libexec/PlistBuddy -c "Print $1" "$app/Contents/Info.plist"; }
v="$(pb CFBundleShortVersionString) ($(pb CFBundleVersion))"
line "version $v, expected $EXPECT: $([ "$v" = "$EXPECT" ] && echo right || echo WRONG)"
within 120 codesign --verify --deep --strict --verbose=2 "$app" > /tmp/cs.txt 2>&1; cs=$?; tail -3 /tmp/cs.txt
line "codesign verify exit $cs | $(codesign -dvv "$app" 2>&1 | grep -E '^Authority=Developer ID Application|^TeamIdentifier|^Notarization' | tr '\n' ' ')"
line "Gatekeeper: $(within 60 spctl --assess --type execute -vv "$app" 2>&1 | tr '\n' ' ' | cut -c1-200)| stapler: $(within 60 xcrun stapler validate "$app" 2>&1 | tail -1)"

step "Opening it as a person would"
open "$app" > "$O/open.txt" 2>&1 & opid=$!
sleep 8; shot open-question
line "Gatekeeper's question: $(osa 'tell application "System Events" to tell process "CoreServicesUIAgent" to get {value of every static text of every window, name of every button of every window}' | tr '\n' ' ' | cut -c1-300)"
for i in 1 2 3 4 5 6; do osa 'tell application "System Events" to tell process "CoreServicesUIAgent" to click button "Open" of window 1' >/dev/null && { echo "pressed Open"; break; }; sleep 1; done
pid=""; haswin() { [ -n "$pid" ] && within 20 /tmp/wins | grep -qE "pid=$pid[[:space:]]+layer=0"; }
winup() { local i; for i in $(seq 1 "$1"); do pid=$(pgrep -x "$exe" | head -1); haswin && return 0; sleep 1; done; return 1; }
winup 40; kill "$opid" 2>/dev/null; sleep 5; pic open-first
sleep 25; line "30 s after opening: $(kill -0 "${pid:-0}" 2>/dev/null && echo running || echo 'NOT RUNNING'), $(haswin && echo 'window on screen' || echo 'NO WINDOW')"
front; ax exact Skip >/dev/null && { ax press Skip >/dev/null; sleep 4; front; }
se 'set position of window 1 to {0, 31}' >/dev/null; se 'set size of window 1 to {1100, 700}' >/dev/null; sleep 2; pic open-app

step "The icon where macOS shows it"
icons() { # $1 light|dark
  /tmp/icon "$app" "$O/icon-$1-system.png"
  shot "icon-$1-screen"; crop "icon-$1-dock" "$(dock_box)" 12
  crop "icon-$1-menubar" "$(osa 'tell application "System Events" to tell process "Kapy Notes" to get {position, size} of menu bar item 1 of menu bar 2' | tr -d '{}')" 14
  within 20 open -R "$app"; sleep 3; osa 'tell application "System Events" to tell process "Finder" to set frontmost to true' >/dev/null
  keys 1 "command down" >/dev/null; sleep 2; crop "icon-$1-finder" "$(finder_win)"; keys w "command down" >/dev/null; }
icons light; dark true; icons dark; dark false

step "A microphone with real sound: BlackHole"
within 600 brew install --cask blackhole-2ch >/tmp/bh.log 2>&1 && within 300 brew install switchaudio-osx >>/tmp/bh.log 2>&1 || tail -5 /tmp/bh.log
sudo launchctl kickstart -k system/com.apple.audio.coreaudiod
for i in $(seq 30); do SwitchAudioSource -a -t input 2>/dev/null | grep -q 'BlackHole 2ch' && break; sleep 1; done
SwitchAudioSource -t input -s 'BlackHole 2ch'; SwitchAudioSource -t output -s 'BlackHole 2ch'; echo "input: $(SwitchAudioSource -c -t input)"

step "A voice note, macOS asking for the microphone with the real signature"
front; code 53; sleep 1; keys n "command down"; sleep 2; typed "Voice note check"; sleep 2; code 36; sleep 1
( for i in $(seq 1 30); do say -a 'BlackHole 2ch' 'This voice note is recorded on the release build, to hear that it is kept.'; done ) & talker=$!
mark=$(date +%s); keys r "command down, shift down"; asked=""
for i in $(seq 1 12); do
  w=$(osa 'tell application "System Events" to tell process "UserNotificationCenter" to get value of every static text of window 1' | tr '\n' ' ')
  if [ -n "$w" ] && [[ "$w" != *rror* ]]; then asked=$w; shot voice-mic-question; osa 'tell application "System Events" to tell process "UserNotificationCenter" to click button "Allow" of window 1' >/dev/null; break; fi
  ax find 'Stop and keep recording' >/dev/null && break; sleep 1
done
line "voice note: macOS asked: ${asked:-nothing}"
rec=""; for i in $(seq 1 15); do rec=$(ax find 'Stop and keep recording' | grep '^found') && break; sleep 1; done; r0=$(date +%s)
[ -z "$rec" ] && { echo "not recording after Allow; pressing again"; front; keys r "command down, shift down"; for i in $(seq 1 15); do rec=$(ax find 'Stop and keep recording' | grep '^found') && break; sleep 1; done; r0=$(date +%s); }
sleep 25; pic voice-recording; ax dump > "$O/voice-recording-ax.txt"
line "voice note: recording: ${rec:-NO} | $(ax find 'Recording' | head -1 | cut -c1-90)"
echo "stop: $(ax xpress 'Stop and keep recording')"; len=$(( $(date +%s) - r0 )); kill "$talker" 2>/dev/null; pkill -x say; sleep 6
pic voice-kept; ax dump > "$O/voice-kept-ax.txt"
line "voice note: ${len} s by the clock; in the note: $(ax find 'voice note, ' | head -1 | cut -c1-120) $(grep -m1 -iE 'AXButton.*[0-9]:[0-9]{2}' "$O/voice-kept-ax.txt" | sed 's/^ *//' | cut -c1-100)"
f=$(find "$HOME/Library/Containers/com.kapybara.kapynotes" -newermt "@$mark" -type f \( -name '*.m4a' -o -name '*.aac' -o -name '*.caf' -o -name '*.wav' \) ! -path '*meetings*' -print0 2>/dev/null | xargs -0 ls -S 2>/dev/null | head -1)
if [ -n "$f" ]; then cp "$f" "$O/voice-note.${f##*.}"; line "voice note: the file: $(python3 -I "$here/loud.py" "$f")"; else line "voice note: NO sound file kept"; fi

play() { local how r; if ax xpress Play > /tmp/play.txt; then how="Play pressed by its name"
  else r=$(ax find 'voice note, ' | head -1 | sed -n 's/.* at \([0-9-]*\),\([0-9-]*\) \([0-9]*\)x\([0-9]*\).*/\1 \2 \3 \4/p')
    if [ -n "$r" ]; then set -- $r "$1"; /tmp/ax at $(( $1 + 30 )) $(( $2 + $4 / 2 )); how="clicked the play button's place at $(( $1 + 30 )),$(( $2 + $4 / 2 ))"; else how="NOTHING TO PRESS"; fi; fi
  sleep 1; pic "$tag-1"; sleep 3; pic "$tag-2"; line "voice note: $tag: $how; then $(ax exact Pause >/dev/null && echo 'Pause shown: playing' || echo 'NO Pause by name, see pictures')"; ax xpress Pause >/dev/null; }
tag=voice-playing; play x
step "Quit, opened again: the voice note is still there and plays"
front; keys q "command down"; for i in $(seq 1 30); do pgrep -x "$exe" >/dev/null || break; sleep 1; done
echo "quit: $(pgrep -x "$exe" >/dev/null && echo 'STILL RUNNING' || echo gone after ${i} s)"
open "$app"; winup 40; sleep 5; front; ax find 'Voice note check' >/dev/null || echo "the note isn't open; see voice-after-restart"
pic voice-after-restart; line "after a restart: the note $(ax find 'Voice note check' >/dev/null && echo there || echo MISSING), its voice note: $(ax find 'voice note, ' | head -1 | cut -c1-120)"
tag=voice-playing-after-restart; play x

step "Crash reports and the app's log"
mkdir -p "$O/crash"; sudo find ~/Library/Logs/DiagnosticReports /Library/Logs/DiagnosticReports -maxdepth 2 -type f -iname '*kapy*' -newermt "$start" -exec cp {} "$O/crash/" \; 2>/dev/null; sudo chown -R "$(id -u)" "$O/crash"
line "crash reports: $(ls "$O/crash" | tr '\n' ' ' | grep . || echo none); running at the end: $(kill -0 "$pid" 2>/dev/null && echo yes || echo NO)"
within 120 log show --start "$start" --style compact --predicate 'process == "Kapy Notes"' > "$O/app-log.txt" 2>&1
pkill -x "$exe"; exit 0
