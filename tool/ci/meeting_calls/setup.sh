#!/bin/bash
# The stand-in apps for integration_test/meeting_calls_test.dart, on a macOS
# runner after mac_microphone.sh has given it a microphone:
#
#   [APP_ID=<bundle id> APP=<its .app>] bash tool/ci/meeting_calls/setup.sh
#
# APP_ID is the Kapy Notes under test (com.kapybara.kapynotes by default);
# with APP its grant names its signature too.
#
# Builds StandIn.swift into four apps with names of their own (a listener,
# Stand-in Call A and B, and a browser under a browser's bundle id), lets
# each use the microphone, and leaves driver.py on 127.0.0.1:47392 opening
# and stopping them as the test asks, for as long as the job runs. Like mac_tests.sh it refuses to run anywhere but CI.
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
system_db="/Library/Application Support/com.apple.TCC/TCC.db"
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
}
standin 'Stand-in Listener' com.example.kapy292.listener
standin 'Stand-in Call A' com.example.kapy292.calla
standin 'Stand-in Call B' com.example.kapy292.callb
# Vivaldi's id, which the app counts as a browser; no runner has Vivaldi.
# Its call is in a helper inside it, as Chrome's is, which the system lists
# as no app of its own.
standin 'Stand-in Browser' com.vivaldi.Vivaldi
helper="$apps/Stand-in Browser.app/Contents/Frameworks/Stand-in Browser Helper.app"
mkdir -p "$helper/Contents/MacOS"
cp "$apps/StandIn" "$helper/Contents/MacOS/StandIn"
cat > "$helper/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.vivaldi.Vivaldi.helper</string><key>CFBundleExecutable</key><string>StandIn</string>
<key>CFBundleName</key><string>Stand-in Browser Helper</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>
PLIST
codesign --force -s - "$helper"
codesign --force -s - "$apps/Stand-in Browser.app"

# The grants go where the film's did on macos-15, the user's database, as
# the app and the bundle's signature. That database exists only once
# something has asked a question: a stand-in asking for the microphone
# makes it.
if [[ ! -f $user_db ]]; then
  open -n "$apps/Stand-in Listener.app" --args listen
  for _ in $(seq 20); do [[ -f $user_db ]] && break; sleep 0.5; done
  pkill -f "Stand-in Listener.app/Contents/MacOS/" || true
fi
[[ -f $user_db ]] && echo "the user's TCC database is there" || echo "no user TCC database: system grants only"
grant() { # $1 database, $2 service, $3 client, $4 client type, $5 csreq hex or NULL
  sudo sqlite3 "$1" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('$2', '$3', $4, 2, 3, 1, $5, 0, 'UNUSED', 0, $(date +%s));"
}
app_id="${APP_ID:-com.kapybara.kapynotes}"
app_req=NULL
if [[ -n ${APP:-} ]]; then
  req="$(mktemp)"
  codesign -d -r- "$APP" 2>/dev/null | sed -n 's/^.*designated => //p' | csreq -r- -b "$req"
  app_req="X'$(xxd -p "$req" | tr -d '\n')'"
fi
for pair in 'Stand-in Listener|com.example.kapy292.listener' 'Stand-in Call A|com.example.kapy292.calla' \
  'Stand-in Call B|com.example.kapy292.callb' 'Stand-in Browser|com.vivaldi.Vivaldi'; do
  IFS='|' read -r name id <<< "$pair"
  req="$(mktemp)"
  codesign -d -r- "$apps/$name.app" 2>/dev/null | sed -n 's/^.*designated => //p' | csreq -r- -b "$req"
  hex="X'$(xxd -p "$req" | tr -d '\n')'"
  for db in "$system_db" "$user_db"; do
    if [[ -f $db ]]; then grant "$db" kTCCServiceMicrophone "$id" 0 "$hex"; fi
  done
done
for db in "$system_db" "$user_db"; do
  [[ -f $db ]] || continue
  # Kapy Notes itself, now that the user's database is there too, and the
  # calls' sound, which it hears through a tap now that they play on
  # another device.
  grant "$db" kTCCServiceMicrophone "$app_id" 0 "$app_req"
  grant "$db" kTCCServiceAudioCapture "$app_id" 0 "$app_req"
  for c in /bin/bash /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner; do
    grant "$db" kTCCServiceMicrophone "$c" 1 NULL
  done
  echo "grants in $db:"
  sudo sqlite3 "$db" "SELECT service, client, auth_value FROM access WHERE service IN ('kTCCServiceMicrophone', 'kTCCServiceAudioCapture');"
done
launchctl kickstart -k "gui/$(id -u)/com.apple.tccd" 2>/dev/null || true
sudo killall tccd 2>/dev/null || true
sleep 8

# The calls play on a speaker of their own, as on a Mac whose microphone
# and speakers are two devices; the microphone stays BlackHole, which is a
# speaker too, like a headset.
speaker="$(SwitchAudioSource -a -t output | grep -v 'BlackHole 2ch' | head -1 || true)"
if [[ -n $speaker ]]; then
  SwitchAudioSource -t output -s "$speaker"
else
  echo 'no output but BlackHole: the calls play on the microphone' >&2
fi

nohup python3 "$here/driver.py" "$apps" 47392 > "$apps/driver.log" 2>&1 &
disown
for _ in $(seq 20); do
  curl -s -o /dev/null http://127.0.0.1:47392/ && break
  sleep 0.5
done
echo "stand-ins in $apps, driver on 127.0.0.1:47392"
