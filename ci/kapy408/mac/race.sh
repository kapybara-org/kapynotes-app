#!/bin/bash
# Twenty voice notes on 1.42.0's public disk image, then twenty on 1.43.0's
# from Desktop release run 52878131898. Each is about 8 s and stopped with a
# real mouse click. The first ten of each are stopped while a voice is
# speaking. The second ten are stopped in a quiet moment after the voice has
# been heard, so a silent discard is not mistaken for the race.
# A lost note is one with no new file in images/ by 10 s after Stop.
set +e -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
O="$PWD/out"; mkdir -p "$O/lost"
exec > >(tee "$O/run.txt") 2>&1
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"
line() { echo "race: $*" | tee -a "$summary" "$O/results.txt"; }
within() { perl -e 'alarm shift; exec @ARGV' "$@"; }
shot() { within 15 screencapture -x "$O/$1.png" && echo "picture: $1.png" || echo "no picture: $1"; }
osa() { within 8 osascript -e "$1" 2>&1; }
se() { osa "tell application \"System Events\" to tell process \"Kapy Notes\" to $1"; }
keys() { osa "tell application \"System Events\" to keystroke \"$1\" using {$2}"; }
code() { osa "tell application \"System Events\" to key code $1"; }
front() { se 'set frontmost to true' >/dev/null; sleep 0.4; }
ax() { within 20 /tmp/ax "$@" 2>&1; }
C="$HOME/Library/Containers/com.kapybara.kapynotes"
app="/Applications/Kapy Notes.app"
exe="Kapy Notes"
bad=0

line "quiet notes: speech for about 6 s, then a quiet moment, then Stop. A note that never heard a sound is thrown away on purpose, and is not this race."

step() { echo; echo "==> $*"; }
for t in ax hand wins; do within 180 xcrun swiftc -O -o /tmp/$t "$here/$t.swift" && echo "$t built" || echo "$t DID NOT BUILD"; done
[ -x /tmp/hand ] || { line "the mouse helper did not build"; exit 1; }
rigdir=$here; source "$here/hands.sh"

step "Letting the runner take pictures and click"
now=$(date +%s); grants=""
sea='/System/Library/CoreServices/System Events.app'
req=$(mktemp); codesign -d -r- "$sea" 2>/dev/null | sed -n 's/^designated => //p' | csreq -r- -b "$req"; seid=$(xxd -p "$req" | tr -d '\n')
for client in /bin/bash /usr/bin/osascript /usr/sbin/screencapture /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner; do
  for svc in kTCCServiceAccessibility kTCCServiceScreenCapture kTCCServiceMicrophone; do
    grants+="INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('$svc', '$client', 1, 2, 3, 1, 0, 'UNUSED', 0, $now);"
  done
  grants+="INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, indirect_object_code_identity, flags, last_modified) VALUES ('kTCCServiceAppleEvents', '$client', 1, 2, 3, 1, 0, 'com.apple.systemevents', X'$seid', 0, $now);"
done
user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
[ -f "$user_db" ] && sqlite3 "$user_db" "$grants" && echo "granted (user)"
sudo sqlite3 '/Library/Application Support/com.apple.TCC/TCC.db' "$grants" && echo "granted"
sudo killall tccd 2>/dev/null; sleep 2

step "A microphone: BlackHole"
within 600 brew install --cask blackhole-2ch >/tmp/bh.log 2>&1 && within 300 brew install switchaudio-osx >>/tmp/bh.log 2>&1 || tail -8 /tmp/bh.log
sudo launchctl kickstart -k system/com.apple.audio.coreaudiod
for i in $(seq 30); do SwitchAudioSource -a -t input 2>/dev/null | grep -q 'BlackHole 2ch' && break; sleep 1; done
SwitchAudioSource -t input -s 'BlackHole 2ch'; SwitchAudioSource -t output -s 'BlackHole 2ch'
line "input: $(SwitchAudioSource -c -t input)"
hear_test

find_voice() {
  local f
  f=$(find "$C/Data/tmp" "$C/Data/Library/Caches" /tmp "${TMPDIR:-/tmp}" -maxdepth 3 -name 'voice-*' -type f 2>/dev/null | head -3)
  [ -n "$f" ] || f=$(find "$C" -name 'voice-*.m4a' -type f 2>/dev/null | head -3)
  echo "$f"
}
said() {
  local p hit
  for p in "Nothing saved: the microphone was silent" "Recording stopped" "Saving voice note" "No sound coming in"; do
    hit=$(/tmp/ax exact "$p" 2>/dev/null | head -1)
    [ -n "$hit" ] && { echo "$hit"; return; }
  done
  echo "no toast text"
}
allow_mic() {
  local i w
  for i in $(seq 1 8); do
    w=$(osa 'tell application "System Events" to tell process "UserNotificationCenter" to get value of every static text of window 1' | tr '\n' ' ')
    if [ -n "$w" ] && [[ "$w" != *rror* ]]; then
      shot "mic-$1"; osa 'tell application "System Events" to tell process "UserNotificationCenter" to click button "Allow" of window 1' >/dev/null
      echo "allowed mic: $w"; return
    fi
    ax find 'Stop and keep recording' | grep -q '^found' && return
    sleep 1
  done
}
winup() {
  local i pid
  for i in $(seq 1 40); do
    pid=$(pgrep -x "$exe" | head -1)
    [ -n "$pid" ] && within 15 /tmp/wins | grep -qE "pid=$pid[[:space:]]+layer=0" && return 0
    sleep 1
  done
  return 1
}

open_app() { # $1 dmg $2 tag (142|143)
  local dmg=$1 tag=$2 vol i
  pkill -x say; pkill -x "$exe"
  for i in $(seq 1 20); do pgrep -x "$exe" >/dev/null || break; sleep 1; done
  rm -rf "$app" "$C"
  for vol in /Volumes/Kapy*; do [ -d "$vol" ] && hdiutil detach "$vol" -quiet; done
  within 90 hdiutil attach "$dmg" -nobrowse
  vol=$(ls -d /Volumes/Kapy* 2>/dev/null | head -1)
  [ -d "${vol:-/no}" ] || { line "$tag disk image did not mount"; return 1; }
  ditto "$vol/Kapy Notes.app" "$app"; hdiutil detach "$vol" -quiet
  local v
  v="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist") ($(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$app/Contents/Info.plist"))"
  line "$tag version $v"
  xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;$(uuidgen)" "$app" 2>/dev/null
  : > "$O/app-$tag-out.txt"; : > "$O/app-$tag-err.txt"
  open --stdout "$O/app-$tag-out.txt" --stderr "$O/app-$tag-err.txt" "$app" > "$O/open-$tag.txt" 2>&1
  if [ $? -ne 0 ]; then
    echo "open --stdout failed: $(cat "$O/open-$tag.txt")"
    open "$app" >> "$O/open-$tag.txt" 2>&1
  fi
  sleep 6
  for i in 1 2 3 4 5 6; do
    osa 'tell application "System Events" to tell process "CoreServicesUIAgent" to click button "Open" of window 1' >/dev/null && { echo "pressed Open"; break; }
    sleep 1
  done
  winup || { line "$tag app had no window"; return 1; }
  sleep 3; front
  ax exact Skip >/dev/null && { ax press Skip >/dev/null; sleep 3; front; }
  se 'set position of window 1 to {0, 31}' >/dev/null
  se 'set size of window 1 to {1100, 700}' >/dev/null
  sleep 1; front; code 53; sleep 0.4
  keys n "command down"; sleep 1; osa "tell application \"System Events\" to keystroke \"Race $tag\""; sleep 0.4; code 36; sleep 1
  shot "$tag-ready"
  return 0
}

one_note() { # $1 tag $2 number $3 speaking|quiet
  local tag=$1 n=$2 kind=$3 name extra voice during pressed click_at shot_at trace late kept said1 said2 talker wp
  name=$(printf '%s-%02d-%s' "$tag" "$n" "$kind")
  pkill -x say
  if [ "$kind" = speaking ]; then
    ( while true; do say -a 'BlackHole 2ch' 'This voice note is still being spoken, one two three four five.'; done ) &
    talker=$!
  else
    ( say -a 'BlackHole 2ch' 'This voice note speaks first, so the microphone is heard, and then it goes quiet before Stop.' ) &
    talker=$!
  fi
  front; keys r "command down, shift down"
  local i rec=""
  for i in $(seq 1 12); do rec=$(ax find 'Stop and keep recording' | grep '^found') && break; sleep 1; done
  if [ -z "$rec" ]; then
    allow_mic "$name"; front; keys r "command down, shift down"
    for i in $(seq 1 10); do rec=$(ax find 'Stop and keep recording' | grep '^found') && break; sleep 1; done
  fi
  if [ -z "$rec" ]; then
    line "$name RIG the recording bar never came up"
    echo RIG > "/tmp/race-result-$name"
    pkill -x say; return
  fi
  if [ "$kind" = speaking ]; then
    sleep 8
  else
    # Speech only after the bar is up, so Stop falls in a quiet moment the mic has already heard.
    kill "$talker" 2>/dev/null; pkill -x say
    ( while true; do say -a 'BlackHole 2ch' 'The microphone has heard this, and now it will go quiet.'; done ) &
    talker=$!
    sleep 6
    kill "$talker" 2>/dev/null; pkill -x say
    sleep 1.5
  fi
  voice=$(find_voice | head -1)
  during="none"
  [ -n "$voice" ] && during="$voice $(stat -f %z "$voice" 2>/dev/null)"
  extra=""
  [ -n "$voice" ] && extra=$(dirname "$voice")
  rm -f /tmp/race-flag
  touch /tmp/race-mark
  python3 -I "$here/watch.py" "$O/$name.log" /tmp/race-flag 10 "$C" $extra > "$O/$name-trace.txt" &
  wp=$!
  sleep 0.3
  pressed=$(hand click 'Stop and keep recording')
  click_at=$(python3 -c 'import time; print("%.3f" % time.time())')
  python3 -c 'import time; print("%.3f" % time.time())' > /tmp/race-flag
  shot "$name"
  shot_at=$(python3 -c 'import time; print("%.3f" % time.time())')
  gap=$(python3 -c "print(int((${shot_at} - ${click_at}) * 1000))")
  [ "$kind" = speaking ] && { kill "$talker" 2>/dev/null; pkill -x say; }
  sleep 0.4; said1=$(said)
  sleep 1.2; shot "$name-2s"; said2=$(said)
  wait "$wp"
  trace=$(grep '^TRACE ' "$O/$name-trace.txt" | tail -1)
  late=$(find "$C" -path '*/images/*' -newer /tmp/race-mark -type f ! -name '*.tmp' 2>/dev/null | head -3 | tr '\n' ' ')
  if [[ "$pressed" != clicked* ]]; then
    kept=RIG
  elif [[ -z "$trace" || "$trace" == *"images=none"* ]]; then
    if [ -n "$late" ]; then kept=LATE; else kept=LOST; cp -f "$O/$name.png" "$O/$name-2s.png" "$O/lost/" 2>/dev/null; fi
  else
    kept=KEPT
  fi
  line "$name $kept | click $pressed | picture ${gap} ms after the click returned | during: $during | $trace | images later: ${late:-none} | said: $said1 || $said2"
  echo "$kept" > "/tmp/race-result-$name"
}

run_version() { # $1 dmg $2 tag
  local dmg=$1 tag=$2 n kind k=0 s=0 q=0 r=0
  step "$tag"
  open_app "$dmg" "$tag" || { bad=1; return; }
  for n in $(seq 1 20); do
    if [ "$n" -le 10 ]; then kind=speaking; else kind=quiet; fi
    one_note "$tag" "$n" "$kind"
    name=$(printf '%s-%02d-%s' "$tag" "$n" "$kind")
    case $(cat "/tmp/race-result-$name" 2>/dev/null) in
      KEPT|LATE) k=$((k+1)); [ "$kind" = speaking ] && s=$((s+1)) || q=$((q+1));;
      RIG) r=$((r+1));;
    esac
  done
  pkill -x "$exe"; sleep 2
  line "$tag kept $k of 20 (speaking $s of 10, quiet $q of 10, rig misses $r)"
  line "$tag app lines: $(grep -h 'KapyNotes:' "$O/app-$tag-out.txt" "$O/app-$tag-err.txt" 2>/dev/null | sort | uniq -c | tr '\n' ' ' | cut -c1-500)"
  [ "$r" -gt 5 ] && bad=1
}

dmg142=$(find dmg142 -name '*.dmg' -type f | head -1)
dmg143=$(find dmg143 -name '*.dmg' -type f | head -1)
sha143=$(shasum -a 256 "$dmg143" | awk '{print $1}')
line "1.43.0 sha256 $sha143 ($(basename "$dmg143"))"
[ "$sha143" = "85be79c16225a70045bd4e857b2e6c158383af928d6686e5d54af796a1c0934e" ] || { line "1.43.0 disk image is not the release file"; bad=1; }
line "1.42.0 sha256 $(shasum -a 256 "$dmg142" | awk '{print $1}') ($(basename "$dmg142"))"

run_version "$dmg142" 142
if [ "$sha143" = "85be79c16225a70045bd4e857b2e6c158383af928d6686e5d54af796a1c0934e" ]; then
  run_version "$dmg143" 143
fi
pkill -x "$exe"; pkill -x say
line "done"
exit $bad
