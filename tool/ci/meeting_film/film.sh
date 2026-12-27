#!/bin/bash
# The film of Kapy Notes recording a meeting and writing its note (KAP-1009,
# KAPY-292), on GitHub's macos-15 runner only: it installs a loopback audio
# driver and writes permission grants into TCC's databases, which the
# runner's SIP being off allows.
#
#   APP=<Kapy Notes.app built with KAPY292_FILM> OUT=<folder> bash film.sh
#
# A made-up video call (VideoCall.swift) holds the microphone. The others'
# lines play through the speakers, which Kapy Notes' call tap hears; the
# person's lines play into the loopback microphone from inside Kapy Notes
# (StageHand, in the film build), which its call tap leaves out, as a voice
# in the room would be. The runner has no speech model of Apple's and no Kapy
# AI, so the film build's two stand-ins write the words (whisper.cpp, here,
# over the very tracks Kapy Notes recorded) and the summary (written in
# advance, as the tests' is).
#
# Then, unfilmed: the same call on loudspeakers, where the microphone hears
# the others too, to see the note keep each line once.
set -uo pipefail

if [[ ${CI:-} != true ]]; then
  echo 'film.sh is for CI runners: it installs an audio driver and edits TCC.' >&2
  exit 2
fi

here="$(cd "$(dirname "$0")" && pwd)"
app="${APP:?the Kapy Notes app to film}"
out="${OUT:-$PWD/out}"
build="$(mktemp -d)"
mkdir -p "$out"
id=com.kapybara.kapynotes.kapy292film
owner='Kapy Notes'
data="$HOME/Library/Containers/$id/Data"
stage="$data/tmp/kapy292-stage"
store="$data/Library/Application Support/$id/kapy-notes.json"
report() { echo "$1" | tee -a "$out/report.txt"; }
ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time*1000'; }
step() { echo "== $(date +%T) $1"; }
event() { echo "$1 $(($(ms) - film_at))" >> "$out/events.txt"; }

step 'the Mac'
sw_vers
system_profiler SPDisplaysDataType | grep -E 'Resolution|Display Type' | head -4

brew install --cask blackhole-2ch >/dev/null && brew install switchaudio-osx whisper-cpp ffmpeg >/dev/null
curl -sSfL -o "$build/ggml-base.en.bin" https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin || exit 1
# The room's track is split where the speech pauses, line by line as the
# Mac's own speech does; whisper.cpp alone runs a loudspeaker room's lines
# together. The call's is written whole: split, its lines run together.
room_vad=()
whisper-cli --help 2>&1 | grep -q -- '--vad' &&
  curl -sSfL -o "$build/vad.bin" https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v5.1.2.bin &&
  room_vad=(--vad --vad-model "$build/vad.bin")
report "words stand-in: $(brew list --versions whisper-cpp), model base.en, on the CPU, the room split at pauses: $([ ${#room_vad[@]} -gt 0 ] && echo yes || echo no)"
output="$(SwitchAudioSource -c -t output)"
sudo launchctl kickstart -k system/com.apple.audio.coreaudiod
for _ in $(seq 30); do
  SwitchAudioSource -a -t input | grep -q 'BlackHole 2ch' && break
  sleep 1
done
SwitchAudioSource -t input -s 'BlackHole 2ch'
SwitchAudioSource -t output -s "$output"
step "input $(SwitchAudioSource -c -t input), output $(SwitchAudioSource -c -t output)"

step 'the stand-ins'
call="$build/Video Call.app"
mkdir -p "$call/Contents/MacOS"
cp "$here/VideoCall.swift" "$build/main.swift"
xcrun swiftc -O -o "$call/Contents/MacOS/Video Call" "$build/main.swift" || exit 1
cat > "$call/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.videocall</string><key>CFBundleExecutable</key><string>Video Call</string>
<key>CFBundleName</key><string>Video Call</string><key>CFBundlePackageType</key><string>APPL</string>
<key>NSMicrophoneUsageDescription</key><string>Test only: a made-up call.</string></dict></plist>
PLIST
codesign --force -s - "$call"
for tool in Pointer Voice Tracks; do
  lower="$(echo "$tool" | tr '[:upper:]' '[:lower:]')"
  cp "$here/$tool.swift" "$build/main.swift"
  xcrun swiftc -O -o "$build/$lower" "$build/main.swift" || exit 1
  codesign --force -s - "$build/$lower"
done
pointer="$build/pointer"

# The film's call, as meeting_notes_test has it: who, on or off the record,
# the line.
lines=(
  "call|on|Morning, can you hear me alright?"
  "you|on|Yes, loud and clear. Shall we start with the launch?"
  "call|on|The store pictures still show the old sidebar."
  "you|on|Then let's move the launch to the twenty-second."
  "call|off|This part is off the record, the budget is tight."
  "you|off|Nobody outside this call should hear that."
  "call|on|Agreed. I'll confirm with them on Monday."
  "you|on|Great. I'll send you the new screenshots today."
)
printf '%s\n' "${lines[@]}" > "$out/lines.txt"
for i in "${!lines[@]}"; do
  IFS='|' read -r who _ line <<< "${lines[$i]}"
  [ "$who" = call ] && voice=Daniel || voice=Samantha
  say -v "$voice" -o "$build/line$i.aiff" "$line" 2>/dev/null || say -o "$build/line$i.aiff" "$line"
done

step 'permissions'
user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
system_db="/Library/Application Support/com.apple.TCC/TCC.db"
grant_bundle() { # $1 service, $2 bundle id, $3 app
  local req hex
  req="$(mktemp)"
  codesign -d -r- "$3" 2>/dev/null | sed -n 's/^.*designated => //p' | csreq -r- -b "$req"
  hex="$(xxd -p "$req" | tr -d '\n')"
  sudo sqlite3 "$user_db" \
    "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('$1', '$2', 0, 2, 3, 1, X'$hex', 0, 'UNUSED', 0, $(date +%s));"
}
grant_path() { # $1 database, $2 service, $3 path
  sudo sqlite3 "$1" \
    "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('$2', '$3', 1, 2, 3, 1, NULL, 0, 'UNUSED', 0, $(date +%s));"
}
grant_bundle kTCCServiceMicrophone "$id" "$app"
grant_bundle kTCCServiceAudioCapture "$id" "$app"
grant_bundle kTCCServiceMicrophone com.example.videocall "$call"
for c in /bin/bash /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner "$pointer" /usr/sbin/screencapture; do
  grant_path "$user_db" kTCCServiceMicrophone "$c"
  for service in kTCCServiceScreenCapture kTCCServiceAccessibility kTCCServicePostEvent; do
    grant_path "$system_db" "$service" "$c"
  done
done
launchctl kickstart -k "gui/$(id -u)/com.apple.tccd" 2>/dev/null
sudo killall tccd 2>/dev/null
sleep 8

step 'Kapy Notes, once to set up, then hidden, with nothing to sync'
defaults write "$id" NSQuitAlwaysKeepsWindows -bool false 2>/dev/null
launch() { # $1 names the launch's output
  open -j -g --stdout "$out/kapy-$1.out" --stderr "$out/kapy-$1.err" "$app"
  for _ in $(seq 60); do pgrep -x "$owner" >/dev/null && break; sleep 0.5; done
  kapy="$(pgrep -x "$owner" | head -1)"
  [ -n "$kapy" ] || { report "FAIL Kapy Notes didn't start"; exit 1; }
  sleep 12
}
# Somebody who records a meeting has used Kapy Notes before: the first
# launch, then its first-run steps marked done, as finishing them would.
quit_kapy() {
  osascript -e "tell application id \"$id\" to quit"
  for _ in $(seq 30); do pgrep -x "$owner" >/dev/null || break; sleep 0.5; done
}
steps_done() {
  python3 - "$store" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
data["setup.v1"] = True
json.dump(data, open(sys.argv[1], "w"))
PY
}
launch first
quit_kapy
steps_done
launch second
mkdir -p "$stage"
for i in "${!lines[@]}"; do cp "$build/line$i.aiff" "$stage/line$i.aiff"; done
"$pointer" move 200 700

# The words stand-in: each track Kapy Notes asks about, written down here.
(
  while true; do
    for want in "$stage"/*.want; do
      [ -e "$want" ] || continue
      name="${want%.want}"
      track="$(cat "$want")"
      rm -f "$want"
      started="$(ms)"
      ffmpeg -nostdin -loglevel error -y -i "$track" -ar 16000 -ac 1 -c:a pcm_s16le "$name.wav"
      vad=(); case "$(basename "$track")" in room*) vad=(${room_vad[@]+"${room_vad[@]}"}) ;; esac
      whisper-cli -ng -t 3 -m "$build/ggml-base.en.bin" ${vad[@]+"${vad[@]}"} -np -oj -of "$name.out" -f "$name.wav" > "$name.log" 2>&1
      cp "$name.out.json" "$out/words-$(basename "$(dirname "$track")")-$(basename "$track").json" 2>/dev/null
      mv "$name.out.json" "$name.json"
      echo "$(basename "$track") $(($(ms) - started)) ms" >> "$out/words.txt"
    done
    sleep 0.2
  done
) &
words_pid=$!

panel() { read -r px py pw ph < <("$pointer" panel "$owner"); }
at() { # $1 right|left, $2 offset, $3 top|bottom, $4 offset: a point on the control
  panel
  [ "$px" = none ] && { echo "0 0"; return; }
  local x y
  [ "$1" = right ] && x=$((px + pw - $2)) || x=$((px + $2))
  [ "$3" = top ] && y=$((py + $4)) || y=$((py + ph - $4))
  echo "$x $y"
}
shot() { screencapture -x "$out/$1.png"; }
say_line() { # $1 index, $2 the room hears the speakers too (a gain), or nothing
  local who
  who="${lines[$1]%%|*}"
  if [ "$who" = call ]; then
    echo "call $1 $("$build/voice" "$build/line$1.aiff")" >> "$out/voices.txt" &
    [ -n "${2:-}" ] && printf '%s\n%s\n' "$stage/line$1.aiff" "$2" > "$stage/echo$1-$(ms).say"
  else
    printf '%s\n1\n' "$stage/line$1.aiff" > "$stage/you$1.say"
    echo "you $1 $(ms)" >> "$out/voices.txt"
  fi
}
record_question() { # waits for the question; $1 names it in the report
  asked="$("$pointer" wait "$owner" 30)"
  if [ "$asked" = timeout ]; then
    shot "no-question-$1"
    report "FAIL $1: no question within 30 s of the call opening the microphone"
    return 1
  fi
  report "PASS $1: the question showed $asked ms after the call opened the microphone"
}

check() { # $1 which meeting, by order, $2 its name in the report, $3 the lines said
  python3 - "$store" "$3" "$1" "$2" <<'PY' | tee -a "$out/report.txt"
import json, re, sys
store, lines_file, which, name = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
def words(t):
    # The same words, however a speech tool writes them.
    t = t.lower().replace("’", "'").replace("'", "").replace("22nd", "twenty second").replace("all right", "alright")
    return re.findall(r"[a-z0-9]+", t)
data = json.load(open(store))
notes = data.get("notes.v2", {}).get("notes", [])
meetings = sorted([(a, n) for n in notes for a in n.get("attachments", []) if str(a.get("hash", "")).startswith("meeting-")], key=lambda p: p[0]["startedAt"])
if len(meetings) <= which:
    print(f"FAIL {name}: no meeting in the notes"); sys.exit()
m, note = meetings[which]
segs = (m.get("transcript") or {}).get("segments", [])
def strings(x):
    if isinstance(x, str): yield x
    elif isinstance(x, dict):
        for v in x.values(): yield from strings(v)
    elif isinstance(x, list):
        for v in x: yield from strings(v)
everything = [s["t"] for s in segs] + list(strings(m.get("outline") or {})) + str(note.get("body", "")).splitlines()
print(f"{name}: stage {m.get('stage')}, gaps {m.get('gaps')}, {len(segs)} lines, outline {'yes' if m.get('outline') else 'no'}")
for s in segs:
    print(f"  [{s['s']/1000:6.1f}] {'You' if s.get('sp') == 0 else 'The others'}: {s['t']}")
ok = True
for raw in open(lines_file).read().splitlines():
    who, record, line = raw.split("|", 2)
    want = words(line)
    best = max([(sum(w in words(s["t"]) for w in want) / len(want), s) for s in segs] or [(0, None)], key=lambda x: x[0])
    times = sum(1 for s in segs if sum(w in words(s["t"]) for w in want) / len(want) >= 0.8)
    if record == "off":
        good = all(sum(w in words(t) for w in want) / len(want) < 0.5 for t in everything)
        print(f"  {'PASS' if good else 'FAIL'} off the record, nowhere: {line}")
    else:
        sp = 0 if who == "you" else 1
        good = best[0] >= 0.8 and best[1].get("sp") == sp and times == 1
        print(f"  {'PASS' if good else 'FAIL'} once, as {'You' if sp == 0 else 'The others'} ({best[0]:.0%} of its words, {times}x): {line}")
    ok = ok and good
print(f"{'PASS' if ok else 'FAIL'} {name}: the note holds what was said")
PY
}

# Where a recording's note goes, unfilmed (the Captain's two suspects):
# 1. the window never shown, the first-run steps done;
# 2. a fresh install, its first-run steps still up.
# Each: a short call, then the notes while the window is still hidden, then
# again once it's shown.
meetings_now() {
  python3 - "$store" "$data/Library/Application Support/$id/meeting-notes.json" <<'PY'
import json, sys
try:
    notes = json.load(open(sys.argv[1])).get("notes.v2", {}).get("notes", [])
except Exception as e:
    print(f"store unreadable ({e})"); sys.exit()
refs = [a for n in notes for a in n.get("attachments", []) if str(a.get("hash", "")).startswith("meeting-")]
try:
    q = json.load(open(sys.argv[2]))
    queue = f"{len(q.get('meetingNotes.waiting.v1') or [])} waiting, {len(q.get('meetingNotes.v1') or [])} jobs"
except Exception:
    queue = "no queue file"
print(f"{len(notes)} notes, {len(refs)} with a meeting ({', '.join(r.get('stage', '?') for r in refs)}); queue: {queue}")
PY
}
diag_call() { # $1 its name
  rm -f "$out/call.txt"
  open -n --stdout "$out/call.txt" --stderr "$out/call.err" "$call" --args call
  for _ in $(seq 500); do grep -q 'call started' "$out/call.txt" 2>/dev/null && break; sleep 0.02; done
  callpid="$(sed -n 's/^call started, pid //p' "$out/call.txt")"
  record_question "$1" || { kill -TERM "$callpid"; return 1; }
  sleep 1.5
  "$pointer" click $(at right 66 top 38)
  sleep 2
  panel
  if [ "$px" != none ] && [ "$ph" -gt 100 ]; then "$pointer" click $(at right 118 bottom 36); fi
  "$pointer" move 300 760
  sleep 1
  for i in 0 1 2 3; do say_line "$i"; sleep 4.5; done
  kill -TERM "$callpid"
  "$pointer" gone "$owner" 30 >/dev/null
  report "$1: recorded, $(ls "$data/Library/Application Support/$id/meetings" 2>/dev/null | wc -l | tr -d ' ') folders"
  sleep 45
  report "$1: window hidden, 45 s after the call: $(meetings_now)"
  shot "diag-$1-hidden"
  open "$app"
  sleep 30
  report "$1: window shown, 30 s on: $(meetings_now)"
  shot "diag-$1-shown"
}
if [ -n "${DIAGNOSE:-}" ]; then
  report "== unfilmed: where a recording's note goes"
  diag_call 'steps done, window never shown'
  quit_kapy
  cp "$data/tmp/kapy292-app.log" "$out/app-1.log" 2>/dev/null
  rm -rf "$HOME/Library/Containers/$id"
  report "fresh install: container removed"
  launch fresh
  mkdir -p "$stage"
  for i in "${!lines[@]}"; do cp "$build/line$i.aiff" "$stage/line$i.aiff"; done
  report "fresh install: first-run steps due: $(grep -o '"setup.v1": *[a-z]*' "$store")"
  diag_call 'fresh install, steps up'
  quit_kapy
  cp "$data/tmp/kapy292-app.log" "$out/app-2.log" 2>/dev/null
  cp "$store" "$out/kapy-notes.json"
  cp "$data/Library/Application Support/$id/meeting-notes.json" "$out/" 2>/dev/null
  cp "$stage"/*.log "$out/" 2>/dev/null
  kill "$words_pid" 2>/dev/null
  echo; cat "$out/report.txt"
  exit 0
fi

step 'filming'
if [ -n "${DIAGNOSE:-}" ]; then
  report "unfilmed: a run to find out why, with no film and no cards"
  sleep 600 &
else
  screencapture -v -C -k -V 900 "$out/film.mov" &
fi
filming=$!
film_at="$(ms)"
sleep 1
[ -n "${DIAGNOSE:-}" ] || "$call/Contents/MacOS/Video Call" card 10 "${OPENING:?the opening card}" &
sleep 10.5
# The window as it is before anything happens, for the film's before.
open "$app"
sleep 1.5
win_before="$("$pointer" window "$owner")"
event before
sleep 3
shot 0-before

open -n --stdout "$out/call.txt" --stderr "$out/call.err" "$call" --args call
for _ in $(seq 500); do grep -q 'call started' "$out/call.txt" 2>/dev/null && break; sleep 0.02; done
callpid="$(sed -n 's/^call started, pid //p' "$out/call.txt")"
event call
record_question film || { kill -INT "$filming"; wait "$filming"; exit 1; }
event question
sleep 2.5
shot 1-question
"$pointer" click $(at right 66 top 38)
sleep 2.5
shot 2-first-time
"$pointer" click $(at right 118 bottom 36)
event recording
sleep 0.8
"$pointer" move 300 760
sleep 1

for i in "${!lines[@]}"; do
  if [ "$i" = 4 ]; then
    panel
    "$pointer" move $((px + pw / 2)) $((py + ph / 2))
    sleep 2
    "$pointer" click $(at left 85 bottom 36)
    event off
    sleep 1
    shot 3-off-the-record
  fi
  if [ "$i" = 6 ]; then
    "$pointer" click $(at left 68 bottom 36)
    event on
    sleep 0.8
    "$pointer" move 300 760
    sleep 0.6
  fi
  say_line "$i"
  sleep 4.5
done
sleep 1.5
kill -TERM "$callpid"
event ended
ended_at="$(ms)"
# The recording stops by itself and the control turns to Writing; then, once
# the note is as complete as it gets here, Notes are ready, whose Open brings
# the window forward with the note in it. Nothing searches for the note.
if [ "$("$pointer" find 'Writing' 30)" = timeout ]; then
  shot no-writing
  report "FAIL no Writing within 30 s of the call ending"
else
  event writing
  report "PASS the recording stopped by itself and Writing showed $(($(ms) - ended_at)) ms after the call ended"
  sleep 1.5
  win_after="$("$pointer" window "$owner")"
  shot 4-writing
  panel
  [ "$px" != none ] && "$pointer" move $((px + pw / 2)) $((py + ph / 2))
  sleep 2.5
  shot 4-writing-open
  "$pointer" move 300 760
fi
if [ "$("$pointer" find 'Notes are ready' 600)" = timeout ]; then
  shot no-ready
  report "FAIL no Notes are ready within 10 minutes"
else
  event ready
  report "PASS Notes are ready showed $(($(ms) - ended_at)) ms after the call ended"
  # Pointed at, it stays past its 10 s.
  panel
  [ "$px" != none ] && "$pointer" move $((px + pw / 3)) $((py + ph - 40))
  sleep 1.5
  shot 5-ready
  open_at="$("$pointer" find 'Open' 3)"
  read -r ox oy <<< "$open_at"
  if [ "$open_at" = timeout ] || [ "$px" = none ] || [ "$oy" -lt "$py" ] || [ "$oy" -gt $((py + ph)) ] || [ "$ox" -lt "$px" ]; then
    open_at="$(at right 71 bottom 40)"
  fi
  "$pointer" click $open_at
  event open
  if [ "$("$pointer" find 'Decisions' 20)" = timeout ]; then
    shot no-note
    report "FAIL Open didn't land in the note"
  else
    event note
    report "PASS Open brought the window forward with the note in it"
    sleep 3
    shot 6-note
    read -r wx wy ww wh <<< "$("$pointer" window "$owner")"
    if [ -n "${ww:-}" ] && [ "$wx" != none ]; then
      ffmpeg -nostdin -loglevel error -y -i "$out/6-note.png" -vf "crop=$((ww - 90)):80:$((wx + 90)):$((wy + 52))" "$build/top.png"
      top="$("$pointer" ocr "$build/top.png" | cut -f3)"
      if echo "$top" | tr '[:upper:]' '[:lower:]' | grep -Eq '^call at [0-9]{1,2}:[0-9]{2}'; then
        report "PASS Open landed at the note's top: its title whole below the tab strip ($top)"
      else
        report "FAIL Open didn't land at the note's top: under the tab strip reads '$top'"
      fi
    fi
    chip="$("$pointer" find 'Recording' 10)"
    if [ "$chip" != timeout ]; then
      "$pointer" click $chip
      event transcript
      sleep 6
      shot 7-transcript
    fi
  fi
fi
for _ in $(seq 120); do grep -q '"stage":"done"' "$store" 2>/dev/null && break; sleep 1; done
check 0 'the filmed call' "$out/lines.txt"
if [ -z "${DIAGNOSE:-}" ] && grep -q '^PASS the filmed call' "$out/report.txt"; then
  "$call/Contents/MacOS/Video Call" card 7 "${CLOSING:?the closing card}" &
  sleep 7.5
fi
kill -INT "$filming" 2>/dev/null; wait "$filming"
event filmed
if [ -z "${DIAGNOSE:-}" ]; then
  python3 "$here/strips.py" "$out/film.mov" "$out/events.txt" "$pointer" "$out" "${win_before:-none}" "${win_after:-none}" | tee -a "$out/report.txt"
  rm -rf "$out/strips"
fi

step 'the same call on loudspeakers, unfilmed'
if [ -n "${DIAGNOSE:-}" ]; then sleep 600 & else screencapture -v -C -k -V 120 "$out/loudspeakers.mov" & fi
filming=$!
open -n --stdout "$out/call2.txt" --stderr "$out/call2.err" "$call" --args call
for _ in $(seq 500); do grep -q 'call started' "$out/call2.txt" 2>/dev/null && break; sleep 0.02; done
callpid="$(sed -n 's/^call started, pid //p' "$out/call2.txt")"
if record_question loudspeakers; then
  sleep 1.5
  "$pointer" click $(at right 66 top 38)
  sleep 1.5
  panel
  [ "$px" != none ] && [ "$ph" -gt 100 ] && "$pointer" click $(at right 118 bottom 36)
  "$pointer" move 300 760
  sleep 1
  for i in "${!lines[@]}"; do
    [ "$(echo "${lines[$i]}" | cut -d'|' -f2)" = off ] && continue
    say_line "$i" 0.35
    sleep 4.5
  done
  sleep 1.5
  kill -TERM "$callpid"
  for _ in $(seq 300); do
    [ "$(grep -o '"stage":"done"' "$store" 2>/dev/null | wc -l)" -ge 2 ] && break
    sleep 1
  done
  grep -v '|off|' "$out/lines.txt" > "$out/lines-loudspeakers.txt"
  check 1 'the call on loudspeakers' "$out/lines-loudspeakers.txt"
fi
kill -INT "$filming" 2>/dev/null; wait "$filming"
kill "$words_pid" 2>/dev/null

step 'what the run shows'
report "the run: $(sw_vers -productVersion), screen $(system_profiler SPDisplaysDataType | sed -n 's/^ *Resolution: //p' | head -1)"
report "events (ms since filming began): $(tr '\n' ' ' < "$out/events.txt")"
report "words written down: $(tr '\n' ';' < "$out/words.txt")"
cp "$store" "$out/kapy-notes.json"
cp "$data/Library/Application Support/$id/meeting-notes.json" "$out/" 2>/dev/null
cp "$data/tmp/kapy292-app.log" "$out/app.log" 2>/dev/null
cp "$stage"/*.log "$out/" 2>/dev/null
cp -R "$data/Library/Application Support/$id/meetings" "$out/meetings" 2>/dev/null
echo; cat "$out/report.txt"
