#!/bin/bash
# AppleCalendarWriter, the change and delete behind the `kapynotes/calendar`
# channel, checked against a scratch calendar on an iPhone simulator:
#
#   bash tool/ci/apple_calendar_writer.sh ios <booted simulator udid>
#
# swiftc compiles ios/Runner/AppleCalendarWriter.swift with
# tool/ci/AppleCalendarWriterCheck.swift into a bare app of its own, given
# full calendar access through simctl. The Mac runs the same file, which
# this checks is byte for byte the iPhone's: the runner's Mac keeps asking
# about calendar access even with a grant written into TCC's databases, so
# the check runs on the iPhone only. It makes its own calendar and removes
# it, but it still writes to the machine's calendars, so like
# mac_apple_import.sh it refuses to run anywhere but CI.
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
*)
  echo "usage: apple_calendar_writer.sh ios <udid>" >&2
  exit 2
  ;;
esac

grep -q '^calendar writer: passed' "$work/out.txt"
