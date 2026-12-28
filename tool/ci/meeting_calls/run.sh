#!/bin/bash
# integration_test/meeting_calls_test.dart on GitHub's macos-15 runner, whose
# user TCC database takes the grants the stand-ins need (the macOS 27 image
# has none, and its system database's microphone grants still prompt):
#
#   APP=<Kapy Notes.app built in profile with -t integration_test/meeting_calls_test.dart> \
#   OUT=<folder> bash tool/ci/meeting_calls/run.sh
#
# The app is the test itself, run on its own: no flutter drive. Its output
# goes to $OUT/calls.txt and calls.err; the driver's log to driver.txt. Fails
# unless every test passed.
set -uo pipefail

if [[ ${CI:-} != true ]]; then
  echo 'run.sh is for CI runners: it installs an audio driver and edits TCC.' >&2
  exit 2
fi

here="$(cd "$(dirname "$0")" && pwd)"
out="${OUT:-$PWD/out}"
mkdir -p "$out"
id="$(defaults read "$APP/Contents/Info.plist" CFBundleIdentifier)"
echo "== the Mac"
sw_vers

bash "$here/../mac_microphone.sh" || exit 1
APP_ID="$id" APP="$APP" bash "$here/setup.sh" || exit 1

echo "== the test, as $id"
open -n --stdout "$out/calls.txt" --stderr "$out/calls.err" "$APP"
result=timeout
for _ in $(seq 600); do
  if grep -qh 'All tests passed!' "$out/calls.txt" "$out/calls.err" 2>/dev/null; then result=passed; break; fi
  if grep -qh 'Some tests failed' "$out/calls.txt" "$out/calls.err" 2>/dev/null; then result=failed; break; fi
  sleep 1
done
curl -s --max-time 90 http://127.0.0.1:47392/log > "$out/driver.txt"
grep -h 'its helper' "${RUNNER_TEMP:-}/meeting-calls/browser.out"
pkill -f "$APP/Contents/MacOS/" 2>/dev/null
cat "$out/calls.txt" "$out/calls.err"
echo "== $result"
[ "$result" = passed ]
