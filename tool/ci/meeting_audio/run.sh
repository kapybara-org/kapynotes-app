#!/bin/bash
# The Mac recorder's check (KAP-1009), on a GitHub macOS runner only: it
# installs a loopback audio driver and writes permission grants into TCC's
# databases, which the runner's SIP being off allows. macos-15, where the
# per-user TCC database exists; GitHub's macOS 27 image has none.
#
#   bash tool/ci/meeting_audio/run.sh
#
# Builds Check.swift with the recorder's own Swift into a small sandboxed app
# under its own bundle id, then runs each mode of Check.swift. The loopback
# device is the microphone and a 3 kHz tone plays into it; a 1 kHz tone plays
# to the default output as the call. Output goes to \$OUT (default ./out).
set -uo pipefail

if [[ ${CI:-} != true ]]; then
  echo 'run.sh is for CI runners: it installs an audio driver and edits TCC.' >&2
  exit 2
fi

here="$(cd "$(dirname "$0")" && pwd)"
runner="$here/../../../macos/Runner"
out="${OUT:-$PWD/out}"
build="$(mktemp -d)"
mkdir -p "$out"
within() { perl -e 'alarm shift; exec @ARGV' "$@"; }
result() { echo "$1" | tee -a "$out/shell.txt"; }

echo "== the Mac"
sw_vers
echo "== sound devices before"
within 60 system_profiler SPAudioDataType | grep -E '^\s{8}[^ ].*:$|Default (Output|Input)'

brew install --cask blackhole-2ch >/dev/null && brew install switchaudio-osx >/dev/null
output="$(SwitchAudioSource -c -t output)"
sudo launchctl kickstart -k system/com.apple.audio.coreaudiod
for _ in $(seq 30); do
  SwitchAudioSource -a -t input | grep -q 'BlackHole 2ch' && break
  sleep 1
done
SwitchAudioSource -t input -s 'BlackHole 2ch'
# The call plays to the output the runner had, never the loopback, or it
# would reach the microphone.
SwitchAudioSource -t output -s "$output"
echo "== input $(SwitchAudioSource -c -t input), output $(SwitchAudioSource -c -t output)"

app() { # $1 variant, $2 sandboxed
  local id="com.kapybara.kapynotes.kapy292check.$1" dir="$build/Check-$1.app"
  mkdir -p "$dir/Contents/MacOS"
  # Top-level code is allowed only in a file named main.swift.
  cp "$here/Check.swift" "$build/main.swift"
  xcrun swiftc -O -o "$dir/Contents/MacOS/Check" \
    "$build/main.swift" "$runner/MeetingRecorder.swift" "$runner/CallWatcher.swift" || return 1
  cp "$build/tone" "$dir/Contents/MacOS/tone"
  cat > "$dir/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$id</string><key>CFBundleExecutable</key><string>Check</string>
<key>CFBundleName</key><string>Kapy recorder check</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/>
<key>NSAudioCaptureUsageDescription</key><string>Test only: records two test tones.</string>
<key>NSMicrophoneUsageDescription</key><string>Test only: records a test tone.</string></dict></plist>
PLIST
  printf '<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><%s/><key>com.apple.security.device.audio-input</key><true/></dict></plist>' "$2" > "$build/$1.entitlements"
  # The tone helper inherits the app's sandbox when the app starts it, so it
  # carries no entitlements of its own.
  codesign --force -s - "$dir/Contents/MacOS/tone"
  codesign --force --options runtime --entitlements "$build/$1.entitlements" -s - "$dir"
}

grant() { # $1 service, $2 variant, [$3 auth_value: 2 allowed, 0 denied]
  local id="com.kapybara.kapynotes.kapy292check.$2" req hex now
  req="$(mktemp)"
  codesign -d -r- "$build/Check-$2.app" 2>/dev/null | sed -n 's/^.*designated => //p' | csreq -r- -b "$req"
  hex="$(xxd -p "$req" | tr -d '\n')"
  now="$(date +%s)"
  sudo sqlite3 "$HOME/Library/Application Support/com.apple.TCC/TCC.db" \
    "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('$1', '$id', 0, ${3:-2}, 3, 1, X'$hex', 0, 'UNUSED', 0, $now);"
  launchctl kickstart -k "gui/$(id -u)/com.apple.tccd" 2>/dev/null
  sudo killall tccd 2>/dev/null
  # The next permission question waits on tccd starting again: let it, so a
  # check timing the start measures the recorder, not tccd.
  sleep 8
  echo "set $1 to ${3:-2} for $id"
}

run() { # $1 variant, $2 mode, [$3 folder]
  echo; echo "== $1: $2"
  within 120 open -W -n --stdout "$out/$1-$2.txt" --stderr "$out/$1-$2.err" \
    "$build/Check-$1.app" --args "$2" ${3:+"$3"}
  cat "$out/$1-$2.txt"
  tail -5 "$out/$1-$2.err" 2>/dev/null
}

xcrun swiftc -O -o "$build/tone" "$here/Tone.swift" || exit 1
xcrun swiftc -O -o "$build/fakecall" "$here/FakeCall.swift" || exit 1
codesign --force -s - "$build/fakecall"
app sandboxed true || { result "FAIL build"; exit 1; }
app plain false || { result "FAIL build"; exit 1; }
for v in sandboxed plain; do grant kTCCServiceMicrophone $v; done
# The fake call is a bare binary started from this shell.
for c in /bin/bash /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner; do
  sudo sqlite3 "$HOME/Library/Application Support/com.apple.TCC/TCC.db" \
    "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('kTCCServiceMicrophone', '$c', 1, 2, 3, 1, NULL, 0, 'UNUSED', 0, $(date +%s));"
done
sudo killall tccd 2>/dev/null; sleep 2
since="$(date '+%Y-%m-%d %H:%M:%S')"

run sandboxed writer

# Watching calls: the app holds the microphone itself the whole time, and a
# fake call holds it for 5 s in the middle.
echo; echo "== sandboxed: watch"
within 60 open -W -n --stdout "$out/sandboxed-watch.txt" --stderr "$out/sandboxed-watch.err" \
  "$build/Check-sandboxed.app" --args watch &
watching=$!
sleep 4
"$build/fakecall" 5 > "$out/fakecall.txt" 2>&1 & fake=$!
wait $fake; wait $watching
cat "$out/fakecall.txt" "$out/sandboxed-watch.txt"
own="$(sed -n 's/^own pid //p' "$out/sandboxed-watch.txt")"
grep -q "call started.*pid: $fake," "$out/sandboxed-watch.txt" && result "PASS the fake call's start was seen" || result "FAIL the fake call's start was seen"
grep -q "call ended.*pid: $fake," "$out/sandboxed-watch.txt" && result "PASS the fake call's end was seen" || result "FAIL the fake call's end was seen"
[ -n "$own" ] && ! grep -q "call .*pid: $own," "$out/sandboxed-watch.txt" && result "PASS Kapy Notes' own microphone never counted" || result "FAIL Kapy Notes' own microphone counted as a call"

# Nothing above records the call, so nothing may have asked for it.
asked="$(within 60 log show --start "$since" --style compact --predicate 'process == "tccd" AND eventMessage CONTAINS[c] "AudioCapture" AND eventMessage CONTAINS[c] "kapy292check"' | grep -c kapy292check)"
[ "$asked" = 0 ] && result "PASS watching calls asked for no System Audio Recording" || result "FAIL watching calls asked for System Audio Recording ($asked lines)"

run sandboxed refused
grant kTCCServiceAudioCapture sandboxed 0
run sandboxed denied
grant kTCCServiceAudioCapture sandboxed
grant kTCCServiceAudioCapture plain
run sandboxed idle
run sandboxed record
run sandboxed stall
run sandboxed only
run sandboxed kill; pkill -f "Check-sandboxed.app/Contents/MacOS/tone"; run sandboxed verify-kill
run sandboxed quit; run sandboxed verify-quit

# A full disk, on a small disk image the sandbox would not let the app reach.
hdiutil create -quiet -size 320m -fs APFS -volname kapyfull "$build/full.dmg"
hdiutil attach -quiet "$build/full.dmg"
run plain disk /Volumes/kapyfull/meeting
hdiutil detach -quiet /Volumes/kapyfull

pkill -f 'Check-.*/tone' 2>/dev/null
cp -R "$build"/*.entitlements "$out/" 2>/dev/null
within 60 log show --start "$since" --style compact --predicate 'process == "tccd" AND eventMessage CONTAINS[c] "kapy292check"' > "$out/tccd.txt" 2>&1
echo
grep -hE '^(PASS|FAIL|SKIP)' "$out"/*.txt
failed="$(cat "$out"/*.txt | grep -c '^FAIL')"
echo "== $failed failed"
[ "$failed" = 0 ]
