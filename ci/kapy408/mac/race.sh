#!/bin/bash
# Twenty voice notes on each disk image. With no arguments: 1.43.0's from
# Desktop release run 52878131898, then the public 1.42.0. Pass
# TAG:PATH[:SHA] to point the same run at any other images, so a later
# build (1.43.1) does not need a new script.
# Each note is about 8 s and stopped with a real mouse click. The first
# ten of each are stopped while a voice is speaking. The second ten are
# stopped in a quiet moment after the voice has been heard, so a silent
# discard is not mistaken for the race.
# A lost note is one with no new file in images/ by 10 s after Stop.
# Each start clicks empty note space below the cards, then the chord.
# If that click cannot find empty space, it does not click, and the job stops.
# If the bar is not up,
# the microphone Allow is clicked and the wait starts again. If the chord
# still does not start a recording, the slash menu's Voice note does.
# The second start that still has no bar stops the job. The toast is read
# from the screenshot, not from an accessibility miss line.
# open --stdout does not return until the app quits, so it is started in
# the background. The launch is judged by the process and the window.
# Every wait is capped, so a stuck step fails within 3 minutes and the
# script still exits with whatever it has.
set +e -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
O="$PWD/out"; mkdir -p "$O/lost"
exec > >(tee "$O/run.txt") 2>&1
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"
line() { echo "race: $*" | tee -a "$summary" "$O/results.txt"; }
# Kill the command and its children. A plain alarm leaves brew and hdiutil
# running, and the script then sits behind them.
within() {
  perl -e '
    my $secs = shift @ARGV;
    $secs = 180 if $secs > 180;
    my $pid = fork();
    exit 125 unless defined $pid;
    if ($pid == 0) {
      setpgrp(0, 0);
      exec @ARGV or exit 127;
    }
    $SIG{ALRM} = sub {
      kill "TERM", -$pid;
      sleep 1;
      kill "KILL", -$pid;
      exit 124;
    };
    alarm $secs;
    waitpid($pid, 0);
    alarm 0;
    my $st = $?;
    exit(128 + ($st & 127)) if $st & 127;
    exit($st >> 8);
  ' "$@"
}
# Reap a background pid, or kill it when the cap is reached. Does not use
# open's exit as a result.
waitcap() {
  local pid=${1:-} secs=${2:-30} i
  [ -n "$pid" ] || return 0
  [ "$secs" -gt 180 ] && secs=180
  for i in $(seq 1 "$secs"); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  kill "$pid" 2>/dev/null
  sleep 1
  kill -9 "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  return 0
}
shot() { within 15 screencapture -x "$O/$1.png" && echo "picture: $1.png" || echo "no picture: $1"; }
osa() { within 8 osascript -e "$1" 2>&1; }
se() { osa "tell application \"System Events\" to tell process \"Kapy Notes\" to $1"; }
keys() { osa "tell application \"System Events\" to keystroke \"$1\" using {$2}"; }
code() { osa "tell application \"System Events\" to key code $1"; }
front() { se 'set frontmost to true' >/dev/null; sleep 0.4; }
ax() { within 20 /tmp/ax "$@" 2>&1; }
# Shadow the binary so a stuck audio switch cannot hold the script.
SwitchAudioSource() {
  local bin
  # type -P skips this function and finds the binary. command -v would not.
  bin=$(type -P SwitchAudioSource 2>/dev/null) || return 1
  within 15 "$bin" "$@"
}
C="$HOME/Library/Containers/com.kapybara.kapynotes"
app="/Applications/Kapy Notes.app"
exe="Kapy Notes"
bad=0
opener=
talker=
rm -f /tmp/race-halt

line "quiet notes: speech for about 6 s, then a quiet moment, then Stop. A note that never heard a sound is thrown away on purpose, and is not this race."

step() { echo; echo "==> $*"; }
for t in ax hand wins; do within 180 xcrun swiftc -O -o /tmp/$t "$here/$t.swift" && echo "$t built" || echo "$t DID NOT BUILD"; done
[ -x /tmp/hand ] || { line "the mouse helper did not build"; exit 1; }
rigdir=$here; source "$here/hands.sh"

step "Letting the runner take pictures and click"
now=$(date +%s); grants=""
sea='/System/Library/CoreServices/System Events.app'
req=$(mktemp)
within 30 bash -c 'codesign -d -r- "$1" 2>/dev/null | sed -n "s/^designated => //p" | csreq -r- -b "$2"' _ "$sea" "$req"
seid=$(xxd -p "$req" | tr -d '\n')
for client in /bin/bash /usr/bin/osascript /usr/sbin/screencapture /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner; do
  for svc in kTCCServiceAccessibility kTCCServiceScreenCapture kTCCServiceMicrophone; do
    grants+="INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('$svc', '$client', 1, 2, 3, 1, 0, 'UNUSED', 0, $now);"
  done
  grants+="INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, indirect_object_code_identity, flags, last_modified) VALUES ('kTCCServiceAppleEvents', '$client', 1, 2, 3, 1, 0, 'com.apple.systemevents', X'$seid', 0, $now);"
done
user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
[ -f "$user_db" ] && within 30 sqlite3 "$user_db" "$grants" && echo "granted (user)"
within 30 sudo sqlite3 '/Library/Application Support/com.apple.TCC/TCC.db' "$grants" && echo "granted"
within 15 sudo killall tccd 2>/dev/null; sleep 2

step "A microphone: BlackHole"
# brew update is what usually sticks. Try without it first.
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ENV_HINTS=1
if ! within 180 brew install --cask blackhole-2ch >/tmp/bh.log 2>&1; then
  echo "blackhole install failed; trying once with a brew update"
  HOMEBREW_NO_AUTO_UPDATE=0 within 180 brew install --cask blackhole-2ch >>/tmp/bh.log 2>&1 || tail -8 /tmp/bh.log
fi
within 180 brew install switchaudio-osx >>/tmp/bh.log 2>&1 || tail -8 /tmp/bh.log
within 30 sudo launchctl kickstart -k system/com.apple.audio.coreaudiod || echo "coreaudiod kickstart failed"
bh_until=$(( $(date +%s) + 45 ))
for i in $(seq 30); do
  [ "$(date +%s)" -ge "$bh_until" ] && break
  SwitchAudioSource -a -t input 2>/dev/null | grep -q 'BlackHole 2ch' && break
  sleep 1
done
SwitchAudioSource -t input -s 'BlackHole 2ch'; SwitchAudioSource -t output -s 'BlackHole 2ch'
line "input: $(SwitchAudioSource -c -t input)"
hear_test
grep -q '^CHECK FAIL the rig hears:' "$O/checks.txt" 2>/dev/null && line "hear test failed; a note that never heard a sound is not this race"

stop_app() {
  pkill -x say 2>/dev/null
  [ -n "${talker:-}" ] && kill "$talker" 2>/dev/null
  talker=
  pkill -x "$exe" 2>/dev/null
  local i
  for i in $(seq 1 15); do pgrep -x "$exe" >/dev/null || break; sleep 1; done
  pkill -9 -x "$exe" 2>/dev/null
  waitcap "${opener:-}" 10
  opener=
}

find_voice() {
  local f
  f=$(within 20 find "$C/Data/tmp" "$C/Data/Library/Caches" /tmp "${TMPDIR:-/tmp}" -maxdepth 3 -name 'voice-*' -type f 2>/dev/null | head -3)
  [ -n "$f" ] || f=$(within 20 find "$C" -name 'voice-*.m4a' -type f 2>/dev/null | head -3)
  echo "$f"
}
said() { # $1 picture. The words on that picture, not an accessibility miss line.
  local text p
  text=$(hand read "$1" 2>/dev/null)
  for p in "Recording stopped" "Nothing saved" "Saving voice note" "Could not save" "No sound" "Starting recording"; do
    echo "$text" | grep -q "$p" && { echo "screen: $p"; return; }
  done
  echo "screen: no toast ($(echo "$text" | tr '\n' ' ' | cut -c1-160))"
}
click_note() {
  front
  hand note
}
abort_click() { # $1 name $2 number. The click missed the empty note. Do not click elsewhere.
  shot "$1-click-miss"
  line "$1 RIG the click would not land in the empty note"
  echo RIG > "/tmp/race-result-$1"
  [ "$2" -gt 1 ] && echo 1 > /tmp/race-halt
  kill "${talker:-}" 2>/dev/null; talker=; pkill -x say
}
wait_bar() { # seconds, at most 30. Prints the found line, or nothing.
  local until i hit
  until=$(( $(date +%s) + ${1:-15} ))
  [ "${1:-15}" -gt 30 ] && until=$(( $(date +%s) + 30 ))
  for i in $(seq 1 10); do
    [ "$(date +%s)" -ge "$until" ] && return 1
    hit=$(ax find 'Stop and keep recording' | grep '^found' | head -1)
    [ -n "$hit" ] && { echo "$hit"; return 0; }
    sleep 1
  done
  return 1
}
menu_start() { # $1 picture name. Note menu if it has a voice item, else the slash menu.
  local items item
  click_note || { echo "menu: no empty note to click"; return 1; }
  items=$(se 'get name of every menu item of menu "Note" of menu bar 1' 2>/dev/null | tr '\n' ' ')
  echo "note menu: ${items:-unreadable}"
  item=$(printf '%s\n' "$items" | tr ',' '\n' | sed 's/^ *//;s/ *$//' | grep -i 'voice' | head -1)
  if [ -n "$item" ]; then
    se "click menu item \"$item\" of menu \"Note\" of menu bar 1" >/dev/null && { echo "menu: Note / $item"; return 0; }
  fi
  code 53
  sleep 0.3
  click_note || { echo "menu: no empty note to click"; return 1; }
  osa 'tell application "System Events" to keystroke "/"' >/dev/null
  sleep 0.6
  osa 'tell application "System Events" to keystroke "voice"' >/dev/null
  sleep 0.5
  shot "$1-menu"
  code 36
  echo "menu: slash Voice note"
}
allow_mic() {
  local i w start
  start=$(date +%s)
  for i in $(seq 1 8); do
    [ $(( $(date +%s) - start )) -ge 45 ] && return
    w=$(osa 'tell application "System Events" to tell process "UserNotificationCenter" to get value of every static text of window 1' | tr '\n' ' ')
    if [ -n "$w" ] && [[ "$w" != *rror* ]]; then
      shot "mic-$1"; osa 'tell application "System Events" to tell process "UserNotificationCenter" to click button "Allow" of window 1' >/dev/null
      echo "allowed mic: $w"; return
    fi
    ax find 'Stop and keep recording' | grep -q '^found' && return
    sleep 1
  done
}
winup() { # seconds, at most 180. True when this app has a real window.
  local limit=${1:-60} i pid start
  [ "$limit" -gt 180 ] && limit=180
  [ "$limit" -lt 1 ] && return 1
  start=$(date +%s)
  while [ $(( $(date +%s) - start )) -lt "$limit" ]; do
    pid=$(pgrep -x "$exe" | head -1)
    [ -n "$pid" ] && within 15 /tmp/wins | grep -qE "pid=$pid[[:space:]]+layer=0" && return 0
    sleep 1
  done
  return 1
}
press_gate() {
  osa 'tell application "System Events" to tell process "CoreServicesUIAgent" to click button "Open" of window 1' >/dev/null && echo "pressed Open"
}
# open --stdout stays until the app quits. Start it in its own session so
# this script never waits on it, with or without job control.
start_open() {
  opener=$(python3 -c '
import os, sys
log, app_out, app_err, app = sys.argv[1:]
pid = os.fork()
if pid > 0:
    print(pid)
    raise SystemExit(0)
os.setsid()
fd = os.open(log, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o644)
os.dup2(fd, 1)
os.dup2(fd, 2)
if fd > 2:
    os.close(fd)
os.execvp("open", ["open", "--stdout", app_out, "--stderr", app_err, app])
' "$4" "$1" "$2" "$3")
  echo "open pid $opener"
}

detach_vol() {
  local vol
  for vol in /Volumes/Kapy*; do
    [ -d "$vol" ] || continue
    within 30 hdiutil detach "$vol" -quiet || within 30 hdiutil detach "$vol" -force || echo "could not detach $vol"
  done
}

open_app() { # $1 dmg $2 tag
  local dmg=$1 tag=$2 vol i launch_until
  stop_app
  within 60 rm -rf "$app" "$C"
  detach_vol
  within 90 hdiutil attach "$dmg" -nobrowse || { line "$tag disk image did not mount"; return 1; }
  vol=$(ls -d /Volumes/Kapy* 2>/dev/null | head -1)
  [ -d "${vol:-/no}" ] || { line "$tag disk image did not mount"; return 1; }
  within 180 ditto "$vol/Kapy Notes.app" "$app" || { line "$tag could not copy the app"; detach_vol; return 1; }
  within 30 hdiutil detach "$vol" -quiet || within 30 hdiutil detach "$vol" -force || echo "could not detach $vol"
  local v
  v="$(within 15 /usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist") ($(within 15 /usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$app/Contents/Info.plist"))"
  line "$tag version $v"
  within 15 xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;$(uuidgen)" "$app" 2>/dev/null
  : > "$O/app-$tag-out.txt"; : > "$O/app-$tag-err.txt"
  launch_until=$(( $(date +%s) + 180 ))
  # Do not wait for open, and do not treat its exit as success or failure.
  start_open "$O/app-$tag-out.txt" "$O/app-$tag-err.txt" "$app" "$O/open-$tag.txt"
  for i in 1 2 3 4 5 6; do
    [ "$(date +%s)" -ge "$launch_until" ] && break
    press_gate || true
    sleep 1
  done
  if ! winup 40; then
    echo "no window after open --stdout ($(cat "$O/open-$tag.txt" 2>/dev/null | tr '\n' ' ' | cut -c1-200)); trying plain open"
    kill "$opener" 2>/dev/null
    opener=
    open "$app" >> "$O/open-$tag.txt" 2>&1 &
    opener=$!
    disown "$opener" 2>/dev/null || disown 2>/dev/null || true
    for i in 1 2 3 4 5 6; do
      [ "$(date +%s)" -ge "$launch_until" ] && break
      press_gate || true
      sleep 1
    done
    i=$(( launch_until - $(date +%s) ))
    [ "$i" -lt 5 ] && i=5
    [ "$i" -gt 60 ] && i=60
    winup "$i" || { line "$tag app had no window"; shot "$tag-no-window"; return 1; }
  fi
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
  local tag=$1 n=$2 kind=$3 name extra voice during pressed click_at shot_at trace late kept said1 said2 wp
  local out_at err_at applog bar_until i rec
  name=$(printf '%s-%02d-%s' "$tag" "$n" "$kind")
  pkill -x say
  if [ "$kind" = speaking ]; then
    ( while true; do say -a 'BlackHole 2ch' 'This voice note is still being spoken, one two three four five.'; done ) &
    talker=$!
  else
    ( say -a 'BlackHole 2ch' 'This voice note speaks first, so the microphone is heard, and then it goes quiet before Stop.' ) &
    talker=$!
  fi
  click_note || { abort_click "$name" "$n"; return; }
  keys r "command down, shift down"
  rec=$(wait_bar 12)
  if [ -z "$rec" ]; then
    allow_mic "$name"
    front
    rec=$(wait_bar 12)
  fi
  if [ -z "$rec" ]; then
    click_note || { abort_click "$name" "$n"; return; }
    keys r "command down, shift down"
    rec=$(wait_bar 12)
  fi
  if [ -z "$rec" ]; then
    shot "$name-chord-miss"
    menu_start "$name" || { abort_click "$name" "$n"; return; }
    rec=$(wait_bar 15)
  fi
  if [ -z "$rec" ]; then
    shot "$name"
    line "$name RIG the recording bar never came up after the chord and the menu"
    echo RIG > "/tmp/race-result-$name"
    [ "$n" -gt 1 ] && echo 1 > /tmp/race-halt
    kill "${talker:-}" 2>/dev/null; talker=; pkill -x say
    return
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
  out_at=$(wc -c < "$O/app-$tag-out.txt" 2>/dev/null || echo 0)
  err_at=$(wc -c < "$O/app-$tag-err.txt" 2>/dev/null || echo 0)
  python3 -I "$here/watch.py" "$O/$name.log" /tmp/race-flag 10 "$C" $extra > "$O/$name-trace.txt" &
  wp=$!
  sleep 0.3
  pressed=$(hand click 'Stop and keep recording')
  click_at=$(python3 -c 'import time; print("%.3f" % time.time())')
  python3 -c 'import time; print("%.3f" % time.time())' > /tmp/race-flag
  shot "$name"
  shot_at=$(python3 -c 'import time; print("%.3f" % time.time())')
  gap=$(python3 -c "print(int((${shot_at} - ${click_at}) * 1000))")
  [ "$kind" = speaking ] && { kill "$talker" 2>/dev/null; talker=; pkill -x say; }
  sleep 0.4; said1=$(said "$O/$name.png")
  sleep 1.2; shot "$name-2s"; said2=$(said "$O/$name-2s.png")
  waitcap "$wp" 120
  trace=$(grep '^TRACE ' "$O/$name-trace.txt" | tail -1)
  late=$(within 20 find "$C" -path '*/images/*' -newer /tmp/race-mark -type f ! -name '*.tmp' 2>/dev/null | head -3 | tr '\n' ' ')
  applog=$( { tail -c +$((out_at + 1)) "$O/app-$tag-out.txt" 2>/dev/null; tail -c +$((err_at + 1)) "$O/app-$tag-err.txt" 2>/dev/null; } | grep 'KapyNotes:' | tr '\n' ' ' | cut -c1-300)
  if [[ "$pressed" != clicked* ]]; then
    kept=RIG
  elif [[ -z "$trace" || "$trace" == *"images=none"* ]]; then
    if [ -n "$late" ]; then kept=FILE; else kept=NONE; cp -f "$O/$name.png" "$O/$name-2s.png" "$O/lost/" 2>/dev/null; fi
  else
    kept=FILE
  fi
  python3 -I - "$O/$name-trace.txt" "$late" > "/tmp/race-hash-$name" <<'PY'
import os, re, sys
trace_path, late = sys.argv[1], sys.argv[2]
text = open(trace_path).read() if os.path.isfile(trace_path) else ""
found = ""
for part in re.split(r"[\s,]+", (late or "") + " " + text):
    base = os.path.basename(part.split(":")[0])
    h = base.split(".")[0]
    if re.fullmatch(r"[0-9a-f]{64}", h):
        found = h
        break
print(found)
PY
  echo "$name" >> /tmp/race-order
  line "$name $kept | click $pressed | picture ${gap} ms after the click returned | during: $during | $trace | images later: ${late:-none} | said: $said1 || $said2 | app: ${applog:-none}"
  echo "$kept" > "/tmp/race-result-$name"
  kill "${talker:-}" 2>/dev/null; talker=
}

reopen_note() { # $1 tag. The app is already quit. Do not wipe the container.
  local tag=$1
  : > "$O/open-$tag-reopen.txt"
  open "$app" >> "$O/open-$tag-reopen.txt" 2>&1
  winup 50 || { line "$tag app had no window after reopen"; shot "$tag-reopen-no-window"; return 1; }
  sleep 2; front
  ax exact Skip >/dev/null && { ax press Skip >/dev/null; sleep 2; front; }
  se 'set position of window 1 to {0, 31}' >/dev/null
  se 'set size of window 1 to {1100, 700}' >/dev/null
  sleep 1; front; code 53; sleep 0.4
  if ! ax find "Race $tag" >/dev/null 2>&1; then
    ax click "Race $tag" >/dev/null 2>&1 || { line "$tag could not find the note after reopen"; shot "$tag-reopen-no-note"; return 1; }
    sleep 1; front
  fi
  shot "$tag-reopened"
  return 0
}

settle_kept() { # $1 tag $2 tried. Quit, open again, and count a note only if its card is still there.
  local tag=$1 tried=$2 nf cards_out cards=0
  sleep 3
  nf=$(within 20 find "$C" -name kapy-notes.json -type f 2>/dev/null | head -1)
  if [ -n "$nf" ]; then cp -f "$nf" "$O/$tag-notes-before.json" || echo "could not copy the notes file"; else line "$tag no notes file before quit"; fi
  stop_app
  reopen_note "$tag" || true
  cards_out=$(hand cards "$O" 2>&1) || true
  printf '%s\n' "$cards_out" | tee -a "$O/cards.txt"
  cards=$(printf '%s\n' "$cards_out" | awk '/^cards: /{print $2; exit}')
  [ -n "$cards" ] || cards=0
  shot "$tag-after-reopen"
  nf=$(within 20 find "$C" -name kapy-notes.json -type f 2>/dev/null | head -1)
  [ -n "$nf" ] && cp -f "$nf" "$O/$tag-notes-after.json"
  python3 -I - "$tag" "$tried" "$cards" "$O/$tag-notes-after.json" "$O/$tag-notes-before.json" "$O" > "$O/$tag-kept.txt" <<'PY'
import json, os, sys
tag, tried_s, cards_s, after_path, before_path, out_dir = sys.argv[1:]
tried = int(tried_s)
try:
    cards = int(cards_s)
except ValueError:
    cards = 0

def voices(path):
    if not path or not os.path.isfile(path):
        return None
    try:
        data = json.load(open(path))
    except Exception:
        return None
    notes = (data.get("notes.v2") or {}).get("notes") or []
    want = "Race %s" % tag
    named = None
    most = []
    for note in notes:
        if not isinstance(note, dict):
            continue
        title = str(note.get("title") or "")
        body = str(note.get("body") or "")
        hashes = [a.get("hash") for a in (note.get("attachments") or []) if isinstance(a, dict) and a.get("kind") == "voice" and a.get("hash")]
        if want in title or body.startswith(want):
            named = hashes
        if len(hashes) > len(most):
            most = hashes
    if named is not None:
        return named
    return most

saved = voices(after_path)
if not saved:
    saved = voices(before_path) or []
saved_set = set(saved)
order = []
if os.path.isfile("/tmp/race-order"):
    order = [ln.strip() for ln in open("/tmp/race-order") if ln.strip()]
kept_names = []
lost = []
for name in order:
    hp = "/tmp/race-hash-%s" % name
    h = open(hp).read().strip() if os.path.isfile(hp) else ""
    trace = ""
    tp = os.path.join(out_dir, "%s-trace.txt" % name)
    if os.path.isfile(tp):
        for ln in open(tp):
            if ln.startswith("TRACE "):
                trace = ln.strip()
    if h and h in saved_set:
        kept_names.append((name, trace or "TRACE none"))
    else:
        lost.append((name, trace or "TRACE none"))
# A card in the saved note counts only when that many cards are on screen.
shown = min(len(kept_names), cards)
print("%s kept %d of %s after quit and reopen (cards on screen %d, voice attachments in the saved note %d)" % (tag, shown, tried, cards, len(saved)))
if cards < len(saved):
    print("%s the saved note has %d voice attachments but only %d cards showed, so the extra saved attachments are not counted as kept" % (tag, len(saved), cards))
for name, trace in lost:
    print("%s LOST | file after Stop: %s" % (name, trace))
if cards < len(kept_names):
    print("%s could not name which %d saved cards did not draw" % (tag, len(kept_names) - cards))
PY
  while IFS= read -r row; do line "$row"; done < "$O/$tag-kept.txt"
}

run_version() { # $1 dmg $2 tag
  local dmg=$1 tag=$2 n kind k=0 s=0 q=0 r=0 name tried=0
  step "$tag"
  rm -f /tmp/race-order
  open_app "$dmg" "$tag" || { bad=1; return; }
  for n in $(seq 1 20); do
    if [ "$n" -le 10 ]; then kind=speaking; else kind=quiet; fi
    one_note "$tag" "$n" "$kind"
    tried=$n
    name=$(printf '%s-%02d-%s' "$tag" "$n" "$kind")
    case $(cat "/tmp/race-result-$name" 2>/dev/null) in
      FILE) k=$((k+1)); [ "$kind" = speaking ] && s=$((s+1)) || q=$((q+1));;
      RIG) r=$((r+1));;
    esac
    if [ -f /tmp/race-halt ]; then
      line "$tag stopped after $name: the click missed the empty note, or the bar never came up"
      bad=1
      break
    fi
  done
  line "$tag files landed $k of $tried (speaking $s of 10, quiet $q of 10, rig misses $r). A note is kept only if its card is still there after reopen."
  line "$tag app lines: $(grep -h 'KapyNotes:' "$O/app-$tag-out.txt" "$O/app-$tag-err.txt" 2>/dev/null | sort | uniq -c | tr '\n' ' ' | cut -c1-500)"
  if [ -f /tmp/race-halt ]; then
    stop_app
    line "$tag stopped before the reopen check"
  else
    settle_kept "$tag" "$tried"
    stop_app
  fi
  [ "$r" -gt 5 ] && bad=1
}

run_listed() { # TAG:PATH[:SHA] ...
  local spec tag rest path sha got
  for spec in "$@"; do
    tag=${spec%%:*}
    rest=${spec#*:}
    path=${rest%%:*}
    if [ "$rest" = "$path" ]; then sha=""; else sha=${rest#*:}; fi
    if [ -f /tmp/race-halt ]; then
      line "stopped; not starting $tag"
      break
    fi
    if [ ! -f "$path" ]; then
      line "$tag disk image missing"
      bad=1
      continue
    fi
    got=$(within 60 shasum -a 256 "$path" | awk '{print $1}')
    line "$tag sha256 $got ($(basename "$path"))"
    if [ -n "$sha" ] && [ "$got" != "$sha" ]; then
      line "$tag disk image is not the expected file"
      bad=1
      continue
    fi
    run_version "$path" "$tag"
  done
}

if [ $# -gt 0 ]; then
  run_listed "$@"
else
  line "this job needs TAG:PATH[:SHA]. A push does not run the old comparison."
  bad=1
fi
stop_app
line "done"
exit $bad
