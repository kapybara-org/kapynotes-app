#!/bin/bash
# One-off (KAPY-292): does a process that only listens show as running
# output, and on which devices, with the input and output on one device (a
# headset, AirPods, BlackHole) and on two? Run after setup.sh built and
# granted the stand-ins. Prints only.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
apps="${RUNNER_TEMP:-$(mktemp -d)}/meeting-calls"
xcrun swiftc -O -o "$apps/Probe" "$here/Probe.swift" || exit 1
echo 'Outputs:'
SwitchAudioSource -a -t output
other="$(SwitchAudioSource -a -t output | grep -v 'BlackHole 2ch' | head -1)"
echo "the other output: $other"

scenario() { # $1 output device, $2 stand-in app, $3 mode
  SwitchAudioSource -t input -s 'BlackHole 2ch' >/dev/null
  SwitchAudioSource -t output -s "$1" >/dev/null
  pkill -f 'Stand-in' 2>/dev/null; sleep 1
  open -n "$apps/$2.app" --args "$3"
  sleep 2
  "$apps/Probe" 4 "$3 in $2, input BlackHole 2ch, output $1"
  pkill -f "$2.app/Contents/MacOS/" 2>/dev/null
  sleep 1
}
pkill -f 'say ' 2>/dev/null; pkill -f 'while true' 2>/dev/null
for out in 'BlackHole 2ch' "$other"; do
  scenario "$out" 'Stand-in Listener' listen
  scenario "$out" 'Stand-in Listener' engine
  scenario "$out" 'Stand-in Call A' call
done
"$apps/Probe" 2 'nothing open'
