#!/bin/bash
# The recorder's VoiceWatch with the sound's format changing under it, as
# AirPods coming in during a call change it (KAPY-292): builds
# integration_test/voice_watch_race.swift with the recorder's own Swift under
# the Thread Sanitizer and fails at the first data race. Needs no microphone
# or permission, only the Mac's sound classifier.
#
#   bash tool/ci/mac_voice_watch.sh
#
# Name it in the Mac run's tests to run it there.
set -u

build="$(mktemp -d)"
# Top-level code is allowed only in a file named main.swift.
cp integration_test/voice_watch_race.swift "$build/main.swift"
xcrun swiftc -sanitize=thread -Onone -o "$build/voice_watch_race" \
  "$build/main.swift" macos/Runner/MeetingRecorder.swift macos/Runner/CallWatcher.swift || {
  echo 'VOICE_WATCH FAIL build'
  exit 1
}
TSAN_OPTIONS='halt_on_error=1 exitcode=66' "$build/voice_watch_race"
code=$?
if [[ $code == 66 ]]; then
  echo 'VOICE_WATCH FAIL a data race (the sanitizer report is above)'
elif [[ $code != 0 ]]; then
  echo "VOICE_WATCH FAIL it ended with $code"
fi
exit "$code"
