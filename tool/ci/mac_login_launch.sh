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

# A call after the login launch (KAP-1009) needs a microphone, which a runner
# has only once mac_microphone.sh has put BlackHole in: the Mac workflow does
# that when this script is named. Without one, the probe says it skips it.
helper=()
if command -v SwitchAudioSource >/dev/null && [[ -n $(SwitchAudioSource -a -t input) ]]; then
  # The runner's only sound device is BlackHole, for input and output alike,
  # so the helper's tone plays on the device it listens on, which CallSense
  # takes for a headset and never asks about. Under Zoom's bundle id it is a
  # known call app, which counts on the microphone alone.
  app=build/CallHelper.app
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS"
  swiftc -O -o "$app/Contents/MacOS/CallHelper" integration_test/login_call_helper.swift
  cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>us.zoom.xos</string>
  <key>CFBundleName</key><string>CallHelper</string>
  <key>CFBundleExecutable</key><string>CallHelper</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>A call for the login launch check.</string>
</dict></plist>
PLIST
  codesign --force -s - "$app"
  # TCC holds an ad hoc signed app to its code hash: without the
  # requirement, macOS asks again instead of using the grant.
  req="$(mktemp)"
  codesign -d -r- "$app" 2>/dev/null | sed -n 's/^.*designated => //p' | csreq -r- -b "$req"
  grant="INSERT OR REPLACE INTO access
    (service, client, client_type, auth_value, auth_reason, auth_version, csreq)
    VALUES ('kTCCServiceMicrophone', 'us.zoom.xos', 0, 2, 4, 1,
      X'$(xxd -p "$req" | tr -d '\n')');"
  sudo sqlite3 '/Library/Application Support/com.apple.TCC/TCC.db' "$grant"
  user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
  if [[ -f $user_db ]]; then sqlite3 "$user_db" "$grant"; fi
  helper=("$PWD/$app")
else
  echo 'LOGIN_LAUNCH SKIP call after the login launch: no microphone on this runner (name this script in the Mac run to have one)'
fi

swift integration_test/login_launch_probe.swift \
  "build/macos/Build/Products/Debug/Kapy Notes.app" ${helper[@]+"${helper[@]}"}
