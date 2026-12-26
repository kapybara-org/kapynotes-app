#!/bin/bash
# The Mac's integration tests under flutter drive on a CI runner, with their
# screenshots saved to build/screenshots:
#
#   bash tool/ci/mac_tests.sh [integration_test/<name>_test.dart ...]
#
# It builds and launches the app under its real bundle id, so it refuses to
# run anywhere but CI. On your own Mac, run one test with flutter test, as
# that test's header says.
#
# With no files it runs every integration_test/*_test.dart except these:
# - phone_*, kapy_ask_box and kapy_ai_sheet, which test the phones' screens;
# - apple_transcribe and voice_recording, which need speech recognition or
#   the microphone. voice_recording runs when it's named, after
#   mac_microphone.sh has given the runner one;
# - apple_import, which reads Notes and Reminders. It runs when it's named,
#   after mac_apple_import.sh has filled them, which sets
#   APPLE_IMPORT_SEEDED=true;
# - gemma_summary and parakeet_transcribe, which skip themselves without
#   their models, 2.6 GB and 670 MB.
#
# Every file runs even when one fails, and the script exits 1 if any did. A
# test that hangs is stopped after 10 minutes.
set -u

if [[ ${CI:-} != true ]]; then
  echo 'mac_tests.sh is for CI runners: it uses the real bundle id.' >&2
  exit 2
fi

if (($#)); then
  tests=("$@")
else
  tests=()
  for test in integration_test/*_test.dart; do
    case ${test#integration_test/} in
      phone_* | kapy_ask_box_test.dart | kapy_ai_sheet_test.dart) ;;
      apple_transcribe_test.dart | voice_recording_test.dart) ;;
      apple_import_test.dart) ;;
      gemma_summary_test.dart | parakeet_transcribe_test.dart) ;;
      *) tests+=("$test") ;;
    esac
  done
fi

# MAC_PROFILE=true builds in profile mode, for a test that times frames.
mode=()
[[ ${MAC_PROFILE:-} == true ]] && mode=(--profile)

status=0
for test in "${tests[@]}"; do
  # KAP-1014's probe only: a file named *_skia_test.dart runs without Impeller.
  if [[ $test == *_skia_test.dart ]]; then
    plutil -replace FLTEnableImpeller -bool NO macos/Runner/Info.plist
  else
    plutil -remove FLTEnableImpeller macos/Runner/Info.plist 2>/dev/null || true
  fi
  flutter drive --no-pub -d macos ${mode[@]+"${mode[@]}"} \
    --driver test_driver/integration_test.dart \
    --target "$test" \
    --dart-define=KAPYNOTES_SYNC=false \
    --dart-define=KAPYNOTES_APPLE_IMPORT_SEEDED="${APPLE_IMPORT_SEEDED:-false}" \
    --timeout=600 || status=1
done
exit "$status"
