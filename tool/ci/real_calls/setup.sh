#!/bin/bash
# The real-calls rig (KAPY-292, KAP-1009), on a macOS runner after
# mac_microphone.sh: installs Zoom, lets it use the microphone and camera,
# lets the driver click (Accessibility and Apple events), and leaves
# driver.py on 127.0.0.1:47393 for zz_kapy292_zoom_test.dart. CI only.
set -uo pipefail
[[ ${CI:-} == true ]] || { echo 'real_calls/setup.sh is for CI runners: it edits TCC.' >&2; exit 2; }

here="$(cd "$(dirname "$0")" && pwd)"
out="${OUT:?}"
mkdir -p "$out"
brew install --cask zoom > "$out/brew-zoom.log" 2>&1 || { tail -20 "$out/brew-zoom.log"; exit 1; }
ls -d /Applications/zoom.us.app

user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
system_db="/Library/Application Support/com.apple.TCC/TCC.db"
grant() { # $1 database, $2 service, $3 client, $4 client type, $5 csreq or NULL, $6 indirect type, $7 indirect id
  sudo sqlite3 "$1" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('$2', '$3', $4, 2, 3, 1, $5, ${6:-0}, '${7:-UNUSED}', 0, $(date +%s));"
}
req="$(mktemp)"
codesign -d -r- /Applications/zoom.us.app 2>/dev/null | sed -n 's/^.*designated => //p' | csreq -r- -b "$req"
zoomreq="X'$(xxd -p "$req" | tr -d '\n')'"
python="$(python3 -c 'import sys, os; print(os.path.realpath(sys.executable))')"
for db in "$system_db" "$user_db"; do
  [[ -f $db ]] || continue
  for service in kTCCServiceMicrophone kTCCServiceCamera kTCCServiceScreenCapture; do
    grant "$db" "$service" us.zoom.xos 0 "$zoomreq"
  done
  grant "$db" kTCCServiceMicrophone com.kapybara.kapynotes 0 NULL
  grant "$db" kTCCServiceAudioCapture com.kapybara.kapynotes 0 NULL
  for client in "$python" /usr/bin/python3 /usr/bin/osascript /bin/bash; do
    grant "$db" kTCCServiceAccessibility "$client" 1 NULL
    grant "$db" kTCCServiceScreenCapture "$client" 1 NULL
    grant "$db" kTCCServiceAppleEvents "$client" 1 NULL 0 com.apple.systemevents
    grant "$db" kTCCServiceAppleEvents "$client" 1 NULL 0 us.zoom.xos
  done
  echo "grants in $db:"
  sudo sqlite3 "$db" "SELECT service, client, auth_value FROM access WHERE client IN ('us.zoom.xos', 'com.kapybara.kapynotes', '$python');"
done
sudo killall tccd 2>/dev/null || true
sleep 8

# Zoom plays the far side on a speaker of its own; the microphone stays
# BlackHole, which the driver's `say` feeds.
speaker="$(SwitchAudioSource -a -t output | grep -v 'BlackHole 2ch' | head -1 || true)"
[[ -n $speaker ]] && SwitchAudioSource -t output -s "$speaker" || echo 'no output but BlackHole' >&2

nohup python3 "$here/driver.py" "$out" 47393 > "$out/driver.log" 2>&1 &
disown
for _ in $(seq 20); do curl -s -o /dev/null http://127.0.0.1:47393/ && break; sleep 0.5; done
curl -s http://127.0.0.1:47393/ && echo " on 127.0.0.1:47393"
