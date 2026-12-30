#!/bin/bash
# AppleCalendarWriter, the change and delete behind the `kapynotes/calendar`
# channel, checked against a scratch calendar on an iPhone simulator or on
# the macOS runner itself:
#
#   bash tool/ci/apple_calendar_writer.sh ios <booted simulator udid>
#   bash tool/ci/apple_calendar_writer.sh macos
#
# swiftc compiles ios/Runner/AppleCalendarWriter.swift with
# tool/ci/AppleCalendarWriterCheck.swift into a bare app of its own, given
# full calendar access: through simctl on the iPhone, and on the Mac by
# writing the grant into TCC's databases, which GitHub's images allow with
# SIP off (as tool/ci/mac_apple_import.sh does). The check makes its own
# calendar and removes it, but it still writes to the machine's calendars,
# so like mac_apple_import.sh it refuses to run anywhere but CI. It fails
# when the iPhone's and the Mac's copies of the writer differ.
set -euo pipefail

if [[ ${CI:-} != true ]]; then
  echo 'apple_calendar_writer.sh is for CI runners: it writes to calendars.' >&2
  exit 2
fi
if ! cmp -s ios/Runner/AppleCalendarWriter.swift macos/Runner/AppleCalendarWriter.swift; then
  echo 'ios/Runner/AppleCalendarWriter.swift and the macos copy differ.' >&2
  exit 1
fi

platform=$1
bundle=com.kapybara.kapynotes.calendar-writer-check
work=build/calendar-writer
sources=(ios/Runner/AppleCalendarWriter.swift tool/ci/AppleCalendarWriterCheck.swift)
rm -rf "$work"

info() {
  cat >"$1/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>CalendarWriterCheck</string>
	<key>CFBundleIdentifier</key>
	<string>$bundle</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>NSCalendarsFullAccessUsageDescription</key>
	<string>Checks the calendar writer.</string>
	<key>NSCalendarsUsageDescription</key>
	<string>Checks the calendar writer.</string>
</dict>
</plist>
PLIST
}

case $platform in
ios)
  udid=$2
  app=$work/CalendarWriterCheck.app
  mkdir -p "$app"
  xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library \
    -target "$(uname -m)-apple-ios17.0-simulator" -module-name CalendarWriterCheck \
    "${sources[@]}" -o "$app/CalendarWriterCheck"
  info "$app"
  xcrun simctl bootstatus "$udid" -b
  xcrun simctl install "$udid" "$app"
  xcrun simctl privacy "$udid" grant calendar "$bundle"
  xcrun simctl launch --console-pty --terminate-running-process "$udid" "$bundle" |
    tee "$work/out.txt"
  ;;
macos)
  app=$work/CalendarWriterCheck.app
  mkdir -p "$app/Contents/MacOS"
  xcrun swiftc -swift-version 5 -parse-as-library \
    -target "$(uname -m)-apple-macos14.0" -module-name CalendarWriterCheck \
    "${sources[@]}" -o "$app/Contents/MacOS/CalendarWriterCheck"
  info "$app/Contents"
  codesign --force --sign - "$app"

  # The app's own code requirement, compiled, as macOS keeps it with a grant
  # it was asked for, so tccd can tell this build is the one allowed. An
  # ad-hoc signature's is implicit, its cdhash, and codesign prints it after
  # a "# ".
  requirement=$(codesign -d -r- "$app" 2>&1 | sed -n 's/^#* *designated => //p')
  echo "code requirement: $requirement"
  csreq=$(mktemp)
  printf '%s\n' "$requirement" | csreq -r- -b "$csreq"
  identity=$(xxd -p "$csreq" | tr -d '\n')
  rm -f "$csreq"
  grant() {
    echo "INSERT OR REPLACE INTO access
      (service, client, client_type, auth_value, auth_reason, auth_version,
       csreq, indirect_object_identifier_type, indirect_object_identifier,
       indirect_object_code_identity, flags, last_modified)
      VALUES ('kTCCServiceCalendar', '$1', $2, 2, 3, 1, $3, NULL, 'UNUSED',
       NULL, 0, $(date +%s));"
  }
  # Run from bash, the check is answered for whichever of these the runner
  # makes responsible for it, as tool/ci/mac_apple_import.sh finds.
  grants=$(grant "$bundle" 0 "X'$identity'")
  for client in "$PWD/$app/Contents/MacOS/CalendarWriterCheck" /bin/bash \
    /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner; do
    grants+=$(grant "$client" 1 NULL)
  done
  user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
  system_db='/Library/Application Support/com.apple.TCC/TCC.db'
  if [[ ! -f $user_db ]]; then
    tccutil reset Calendar "$bundle" >/dev/null 2>&1 || true
    sleep 2
  fi
  if [[ ! -f $user_db ]]; then
    mkdir -p "$(dirname "$user_db")"
    sudo cp "$system_db" "$user_db"
    sudo chown "$USER" "$user_db"
    sqlite3 "$user_db" 'DELETE FROM access;'
  fi
  sqlite3 "$user_db" "$grants"
  sudo sqlite3 "$system_db" "$grants"
  launchctl kickstart -k "gui/$(id -u)/com.apple.tccd" || true
  sleep 2

  # macOS has no timeout(1).
  perl -e 'alarm shift; exec @ARGV' 300 \
    "$app/Contents/MacOS/CalendarWriterCheck" >"$work/out.txt" 2>&1 || true
  cat "$work/out.txt"
  if ! grep -q '^calendar writer: passed' "$work/out.txt"; then
    echo "::group::TCC grants and decisions"
    sqlite3 "$user_db" "SELECT 'user', service, client, auth_value, auth_reason FROM access WHERE service = 'kTCCServiceCalendar';"
    sudo sqlite3 "$system_db" "SELECT 'system', service, client, auth_value, auth_reason FROM access WHERE service = 'kTCCServiceCalendar';"
    log show --last 5m --style compact --predicate 'process == "tccd"' 2>/dev/null |
      grep -E 'kTCCServiceCalendar|CalendarWriterCheck' |
      grep -E 'Granting|Denying|PROMPTING|csreq|responsible|ATTRIBUTION' | tail -30
    echo "::endgroup::"
  fi
  ;;
*)
  echo "usage: apple_calendar_writer.sh ios <udid> | macos" >&2
  exit 2
  ;;
esac

grep -q '^calendar writer: passed' "$work/out.txt"
