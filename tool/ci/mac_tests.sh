#!/bin/bash
# The Mac's integration tests under flutter drive on a CI runner, with their
# screenshots saved to build/screenshots:
#
#   bash tool/ci/mac_tests.sh [integration_test/<name>_test.dart ...]
#
# A file may also be tool/ci/mac_login_launch.sh, the launch at login, which
# it runs as it is rather than under flutter drive.
#
# It builds and launches the app under its real bundle id, so it refuses to
# run anywhere but CI. On your own Mac, run one test with flutter test, as
# that test's header says.
#
# With no files it runs mac_login_launch.sh first, then every
# integration_test/*_test.dart except these:
# - phone_*, kapy_ask_box and kapy_ai_sheet, which test the phones' screens;
# - apple_transcribe and voice_recording, which need speech recognition or
#   the microphone. voice_recording runs when it's named, after
#   mac_microphone.sh has given the runner one;
# - meeting_calls, which needs the microphone and the stand-in apps that
#   meeting_calls/setup.sh starts. It runs when it's named, after both;
# - apple_import, which reads Notes and Reminders. It runs when it's named,
#   after mac_apple_import.sh has filled them, which sets
#   APPLE_IMPORT_SEEDED=true;
# - gemma_summary and parakeet_transcribe, which skip themselves without
#   their models, 2.6 GB and 670 MB;
# - meeting_control_linux, which drives the Linux runner's own window under
#   X11 and asks xwininfo where it is, and meeting_control_windows, which
#   does the same with the Windows runner's.
#
# one_copy_mac runs last: it opens a second copy of the app, which quits by
# itself, and no other file's app should meet it.
#
# Every file runs even when one fails, and the script exits 1 if any did. A
# file still running after 10 minutes, build included, is stopped with the app
# it runs and counts as failed: flutter drive's own --timeout doesn't end a
# test that waits for ever.
set -u

if [[ ${CI:-} != true ]]; then
  echo 'mac_tests.sh is for CI runners: it uses the real bundle id.' >&2
  exit 2
fi

if (($#)); then
  tests=("$@")
else
  tests=(tool/ci/mac_login_launch.sh)
  for test in integration_test/*_test.dart; do
    case ${test#integration_test/} in
      phone_* | kapy_ask_box_test.dart | kapy_ai_sheet_test.dart) ;;
      apple_transcribe_test.dart | voice_recording_test.dart) ;;
      meeting_calls_test.dart) ;;
      apple_import_test.dart) ;;
      gemma_summary_test.dart | parakeet_transcribe_test.dart) ;;
      meeting_control_linux_test.dart | meeting_control_windows_test.dart) ;;
      one_copy_mac_test.dart) ;;
      *) tests+=("$test") ;;
    esac
  done
  tests+=(integration_test/one_copy_mac_test.dart)
fi

# Runs a command for at most 10 minutes. The command gets its own process
# group, so stopping it stops flutter drive, its build and its tools at once;
# the app goes by its name, since macOS may start it outside that group.
within_limit() {
  local stopped="${TMPDIR:-/tmp}/mac-tests-stopped.$$"
  rm -f "$stopped"
  set -m
  "$@" &
  local job=$!
  set +m
  (
    sleep 600
    kill -0 "$job" 2>/dev/null || exit
    touch "$stopped"
    echo "::error::$test ran for 10 minutes and was stopped"
    kill -TERM -- "-$job" 2>/dev/null
    pkill -TERM -x 'Kapy Notes'
    sleep 15
    kill -KILL -- "-$job" 2>/dev/null
    pkill -KILL -x 'Kapy Notes'
  ) 2>/dev/null &
  local watchdog=$!
  wait "$job"
  local code=$?
  if [[ -e $stopped ]]; then
    wait "$watchdog"
    rm -f "$stopped"
    return 1
  fi
  pkill -P "$watchdog" sleep
  kill "$watchdog" 2>/dev/null
  wait "$watchdog" 2>/dev/null
  return "$code"
}

# MAC_PROFILE=true builds in profile mode, for a test that times frames.
mode=()
[[ ${MAC_PROFILE:-} == true ]] && mode=(--profile)

status=0
for test in "${tests[@]}"; do
  if [[ $test == *.sh ]]; then
    within_limit bash "$test" || status=1
    continue
  fi
  # window_buttons_test reads the window off the screen, the buttons macOS
  # draws included, and mac_menu_bar_test the screen with each of the app's
  # menus open (test_driver/integration_test.dart).
  shots=()
  if [[ $test == */window_buttons_test.dart || $test == */mac_menu_bar_test.dart ]]; then
    export KAPYNOTES_DEVICE_SHOTS=macos
    shots=(--dart-define=KAPYNOTES_DEVICE_SHOTS=macos)
  else
    unset KAPYNOTES_DEVICE_SHOTS
  fi
  within_limit flutter drive --no-pub -d macos ${mode[@]+"${mode[@]}"} \
    ${shots[@]+"${shots[@]}"} \
    --driver test_driver/integration_test.dart \
    --target "$test" \
    --dart-define=KAPYNOTES_SYNC=false \
    --dart-define=KAPYNOTES_APPLE_IMPORT_SEEDED="${APPLE_IMPORT_SEEDED:-false}" \
    --timeout=600 || status=1
done
exit "$status"
