#!/bin/bash
# The Mac opening Kapy Notes as it logs in (KAP-1049), which flutter drive
# can't do: builds the app from lib/main.dart, without sync, and runs
# integration_test/login_launch_probe.swift on it. That launches it as Finder
# does and then as macOS does at login, and fails if the window ever comes on
# screen at login.
#
#   bash tool/ci/mac_login_launch.sh
#
# mac_tests.sh runs it first. It empties the app's own data before the
# first launch and after the last, so it refuses to run anywhere but CI.
set -eu

if [[ ${CI:-} != true ]]; then
  echo 'mac_login_launch.sh is for CI runners: it empties the app data.' >&2
  exit 2
fi

flutter build macos --debug --no-pub --dart-define=KAPYNOTES_SYNC=false
swift integration_test/login_launch_probe.swift \
  "build/macos/Build/Products/Debug/Kapy Notes.app"
