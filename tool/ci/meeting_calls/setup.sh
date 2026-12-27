#!/bin/bash
# The stand-in apps for integration_test/meeting_calls_test.dart, on a macOS
# runner after mac_microphone.sh has given it a microphone:
#
#   bash tool/ci/meeting_calls/setup.sh
#
# Builds StandIn.swift into three apps with names of their own (a listener,
# Stand-in Call A and B), lets each use the microphone, and leaves driver.py
# on 127.0.0.1:47392 opening and stopping them as the test asks, for as long
# as the job runs. Like mac_tests.sh it refuses to run anywhere but CI.
set -euo pipefail

if [[ ${CI:-} != true ]]; then
  echo 'setup.sh is for CI runners: it edits TCC.' >&2
  exit 2
fi

here="$(cd "$(dirname "$0")" && pwd)"
apps="${RUNNER_TEMP:-$(mktemp -d)}/meeting-calls"
mkdir -p "$apps"
xcrun swiftc -O -o "$apps/StandIn" "$here/StandIn.swift"

user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
standin() { # $1 name, $2 bundle id
  local dir="$apps/$1.app"
  mkdir -p "$dir/Contents/MacOS"
  cp "$apps/StandIn" "$dir/Contents/MacOS/StandIn"
  cat > "$dir/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$2</string><key>CFBundleExecutable</key><string>StandIn</string>
<key>CFBundleName</key><string>$1</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Test only: holds the microphone, keeps nothing.</string></dict></plist>
PLIST
  codesign --force -s - "$dir"
  # The grant names the app's signature too, as tccd checks it.
  local req hex
  req="$(mktemp)"
  codesign -d -r- "$dir" 2>/dev/null | sed -n 's/^.*designated => //p' | csreq -r- -b "$req"
  hex="$(xxd -p "$req" | tr -d '\n')"
  local grant="INSERT OR REPLACE INTO access
    (service, client, client_type, auth_value, auth_reason, auth_version, csreq)
    VALUES ('kTCCServiceMicrophone', '$2', 0, 2, 4, 1, X'$hex');"
  sudo sqlite3 '/Library/Application Support/com.apple.TCC/TCC.db' "$grant"
  if [[ -f $user_db ]]; then sqlite3 "$user_db" "$grant"; fi
}
standin 'Stand-in Listener' com.example.kapy292.listener
standin 'Stand-in Call A' com.example.kapy292.calla
standin 'Stand-in Call B' com.example.kapy292.callb
sudo killall tccd 2>/dev/null || true

nohup python3 "$here/driver.py" "$apps" 47392 > "$apps/driver.log" 2>&1 &
disown
for _ in $(seq 20); do
  curl -s -o /dev/null http://127.0.0.1:47392/ && break
  sleep 0.5
done
echo "stand-ins in $apps, driver on 127.0.0.1:47392"
