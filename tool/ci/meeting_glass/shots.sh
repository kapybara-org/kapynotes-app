#!/bin/bash
# The meeting control's flow shots (KAP-1009) on a GitHub macOS runner:
# integration_test/meeting_glass_shots_test.dart, run as the app itself,
# once over a light desktop and once over a dark one. Prints the clicks that
# reached the desktop and how often the Mac said "Resize timed out".
#
#   APP=<Kapy Notes.app built in profile with -t integration_test/meeting_glass_shots_test.dart> \
#   OUT=<folder> bash tool/ci/meeting_glass/shots.sh
#
# Fails unless both runs passed; the pictures up to a failure stay in $OUT.
set -uo pipefail

if [[ ${CI:-} != true ]]; then
  echo 'shots.sh is for CI runners: it changes the appearance and edits TCC.' >&2
  exit 2
fi

here="$(cd "$(dirname "$0")" && pwd)"
out="${OUT:-$PWD/out}"
build="${RUNNER_TEMP:-/tmp}/meeting-glass"
mkdir -p "$out" "$build"
echo "== the Mac"
sw_vers
system_profiler SPDisplaysDataType 2>/dev/null | grep -E 'Resolution|Retina' | head -4

echo "== tools"
xcrun swiftc -O -o "$build/backdrop" "$here/Backdrop.swift" || exit 1
xcrun swiftc -O -o "$build/pointer" "$here/../meeting_film/Pointer.swift" || exit 1
xcrun swiftc -O -o "$build/press" "$here/Press.swift" || exit 1

echo "== permissions"
system_db="/Library/Application Support/com.apple.TCC/TCC.db"
user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
grant_path() { # $1 database, $2 service, $3 path
  sudo sqlite3 "$1" \
    "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('$2', '$3', 1, 2, 3, 1, NULL, 0, 'UNUSED', 0, $(date +%s));" \
    || echo "could not grant $2 to $3"
}
for c in /bin/bash /usr/bin/python3 /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner "$build/pointer" "$build/press" /usr/sbin/screencapture; do
  grant_path "$system_db" kTCCServiceScreenCapture "$c"
  grant_path "$system_db" kTCCServicePostEvent "$c"
done
for c in /bin/bash /usr/bin/osascript; do
  sudo sqlite3 "$user_db" \
    "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('kTCCServiceAppleEvents', '$c', 1, 2, 3, 1, NULL, 0, 'com.apple.systemevents', 0, $(date +%s));" \
    || echo "could not let $c ask System Events"
done
launchctl kickstart -k "gui/$(id -u)/com.apple.tccd" 2>/dev/null
sudo killall tccd 2>/dev/null
sleep 5

# A crash is written down, not put on screen over the next pictures.
defaults write com.apple.CrashReporter DialogType none

mkdir -p "$build/state"
echo light > "$build/state/desk"
python3 "$here/host.py" "$out" "$build/state" "$build/pointer" "$build/press" > "$out/host.txt" 2>&1 &
host=$!
trap 'kill $host 2>/dev/null; pkill -f "$build/backdrop" 2>/dev/null' EXIT
"$build/pointer" move 4 600

result=passed
for desk in light dark; do
  echo "== over a $desk desktop"
  [ "$desk" = dark ] && wanted=true || wanted=false
  if ! osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $wanted" 2>"$out/appearance-$desk.err"; then
    echo "System Events refused ($(cat "$out/appearance-$desk.err")); the setting instead"
    if [ "$desk" = dark ]; then defaults write -g AppleInterfaceStyle Dark; else defaults delete -g AppleInterfaceStyle 2>/dev/null; fi
  fi
  echo "appearance now: $(defaults read -g AppleInterfaceStyle 2>/dev/null || echo Light)"
  echo "$desk" > "$build/state/desk"
  "$build/backdrop" "$desk" > "$out/backdrop-$desk.txt" 2>&1 &
  sleep 3
  open -n -g --stdout "$out/$desk.txt" --stderr "$out/$desk.err" "$APP"
  run=timeout
  for _ in $(seq 420); do
    if grep -qh 'All tests passed!' "$out/$desk.txt" "$out/$desk.err" 2>/dev/null; then run=passed; break; fi
    if grep -qh 'Some tests failed' "$out/$desk.txt" "$out/$desk.err" 2>/dev/null; then run=failed; break; fi
    sleep 1
  done
  for _ in $(seq 60); do pgrep -qx screencapture || break; sleep 1; done
  pkill -f "$APP/Contents/MacOS/" 2>/dev/null
  pkill -f "$build/backdrop" 2>/dev/null
  for report in "$HOME"/Library/Logs/DiagnosticReports/*Kapy* /Library/Logs/DiagnosticReports/*Kapy*; do
    [ -f "$report" ] && cp "$report" "$out/crash-$desk-$(basename "$report")"
  done
  grep -v 'Resize timed out' "$out/$desk.txt"
  echo "Resize timed out: $(grep -c 'Resize timed out' "$out/$desk.txt") times"
  echo "clicks that reached the desktop:"; grep '^click' "$out/backdrop-$desk.txt" || echo "  none"
  cat "$out/$desk.err"
  echo "== $desk: $run"
  [ "$run" = passed ] || result=failed
  sleep 2
done
cat "$out/host.txt"
ls -la "$out"
echo "== $result"
[ "$result" = passed ]
