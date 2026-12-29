#!/bin/bash
# Part A2 of the real-calls rig (KAPY-292, KAP-1009), on a macOS runner
# after mac_microphone.sh: browser calls with no account. MiroTalk P2P on
# localhost is the room; the far side is a Chrome for Testing whose fake
# microphone plays six set sentences; our side is the Mac's own Chrome,
# Edge, Firefox and Safari, each allowed the microphone (BlackHole). Leaves
# driver.py on 127.0.0.1:47393 for zz_kapy292_browser_test.dart. CI only.
set -uo pipefail
[[ ${CI:-} == true ]] || { echo 'real_calls/browsers.sh is for CI runners: it edits TCC.' >&2; exit 2; }

here="$(cd "$(dirname "$0")" && pwd)"
out="${OUT:?}"
work="${RUNNER_TEMP:?}/a2"
plistbuddy="${PLISTBUDDY:-/usr/libexec/PlistBuddy}"
apps_root="${APPLICATIONS:-/Applications}"
mkdir -p "$out" "$work"

# The browsers, where the image lacks one.
for cask in google-chrome microsoft-edge firefox; do
  case $cask in
    google-chrome) app="$apps_root/Google Chrome.app" ;;
    microsoft-edge) app="$apps_root/Microsoft Edge.app" ;;
    firefox) app="$apps_root/Firefox.app" ;;
  esac
  [[ -d $app ]] || brew install --cask "$cask" >> "$out/brew-browsers.log" 2>&1 || echo "no $cask" >&2
  [[ -d $app ]] && echo "$app $("$plistbuddy" -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
done
sudo safaridriver --enable || echo 'safaridriver --enable failed' >&2
python3 -m pip install --quiet --break-system-packages selenium==4.55.0 2>/dev/null \
  || python3 -m pip install --quiet --user selenium==4.55.0

# The far side's browser: Chrome for Testing, a bundle the app doesn't
# count as a browser, which never opens a real microphone.
(cd "$work" && npx -y @puppeteer/browsers install chrome@stable > cft.txt 2>&1 \
  && npx -y @puppeteer/browsers install chromedriver@stable > cftd.txt 2>&1)
far_chrome="$(awk '/^chrome@/ {$1=""; sub(/^ /, ""); print}' "$work/cft.txt" | tail -1)"
far_driver="$(awk '/^chromedriver@/ {$1=""; sub(/^ /, ""); print}' "$work/cftd.txt" | tail -1)"
echo "far side: $far_chrome / $far_driver"
[[ -x $far_chrome ]] || { cat "$work/cft.txt"; exit 1; }

# The six set sentences, each said once with a pause, as the far side's
# microphone: Chrome plays the file over and over.
say -v Samantha -o "$work/sentences.wav" --file-format=WAVE --data-format=LEI16@48000 \
  "The library opens at nine on Saturday. [[slnc 1500]] Maria will bring the blue folders to the office. [[slnc 1500]] We moved the garden party to the fourteenth of June. [[slnc 1500]] The train to Lisbon leaves from platform seven. [[slnc 1500]] Please send the invoice before the end of the month. [[slnc 1500]] The new kettle in the kitchen is broken again. [[slnc 3000]]" \
  || say -o "$work/sentences.wav" --file-format=WAVE --data-format=LEI16@48000 \
  "The library opens at nine on Saturday. Maria will bring the blue folders to the office. We moved the garden party to the fourteenth of June. The train to Lisbon leaves from platform seven. Please send the invoice before the end of the month. The new kettle in the kitchen is broken again."
ls -l "$work/sentences.wav" || exit 1

# MiroTalk P2P at a fixed commit, on localhost: no account, no STUN or TURN.
mirotalk=7c23d1601b2c3ac206231b6214570020f2410d04
git init -q "$work/mirotalk" \
  && git -C "$work/mirotalk" fetch -q --depth 1 https://github.com/miroslavpejic85/mirotalk.git "$mirotalk" \
  && git -C "$work/mirotalk" checkout -q FETCH_HEAD || exit 1
(cd "$work/mirotalk" && npm ci --no-audit --no-fund --loglevel=error > "$out/mirotalk-npm.log" 2>&1) \
  || { tail -20 "$out/mirotalk-npm.log"; exit 1; }
cp "$work/mirotalk/.env.template" "$work/mirotalk/.env"
cp "$work/mirotalk/app/src/config.template.js" "$work/mirotalk/app/src/config.js"
sed -i '' -e 's/^PORT=3000/PORT=47394/' -e 's/^STUN_SERVER_ENABLED=true/STUN_SERVER_ENABLED=false/' \
  -e 's/^TURN_SERVER_ENABLED=true/TURN_SERVER_ENABLED=false/' -e 's/^SURVEY_ENABLED=true/SURVEY_ENABLED=false/' \
  -e "s/^JWT_KEY=.*/JWT_KEY=$(openssl rand -hex 32)/" "$work/mirotalk/.env"
(cd "$work/mirotalk" && nohup node app/src/server.js > "$out/mirotalk.log" 2>&1 &)
for _ in $(seq 40); do curl -s -o /dev/null http://localhost:47394/ && break; sleep 0.5; done
curl -s -o /dev/null -w 'MiroTalk %{http_code}\n' http://localhost:47394/

user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
system_db="${TCC_ROOT:-}/Library/Application Support/com.apple.TCC/TCC.db"
grant() { # $1 database, $2 service, $3 client, $4 client type, $5 csreq or NULL, $6 indirect type, $7 indirect id
  sudo sqlite3 "$1" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('$2', '$3', $4, 2, 3, 1, $5, ${6:-0}, '${7:-UNUSED}', 0, $(date +%s));"
}
designated() { # app $1's designated requirement, as TCC stores it
  local req; req="$(mktemp)"
  if codesign -d -r- "$1" 2>/dev/null | sed -n 's/^.*designated => //p' | csreq -r- -b "$req" 2>/dev/null; then
    echo "X'$(xxd -p "$req" | tr -d '\n')'"
  else
    echo NULL
  fi
}
python="$(python3 -c 'import sys, os; print(os.path.realpath(sys.executable))')"
apps=(
  "com.google.Chrome:$apps_root/Google Chrome.app"
  "com.microsoft.edgemac:$apps_root/Microsoft Edge.app"
  "org.mozilla.firefox:$apps_root/Firefox.app"
  "com.apple.Safari:$apps_root/Safari.app"
  "$("$plistbuddy" -c 'Print CFBundleIdentifier' "${far_chrome%/MacOS/*}/Info.plist"):${far_chrome%/Contents/MacOS/*}"
)
for db in "$system_db" "$user_db"; do
  [[ -f $db ]] || continue
  for entry in "${apps[@]}"; do
    id="${entry%%:*}"; path="${entry#*:}"
    [[ -d $path ]] && grant "$db" kTCCServiceMicrophone "$id" 0 "$(designated "$path")"
  done
  grant "$db" kTCCServiceMicrophone com.kapybara.kapynotes 0 NULL
  grant "$db" kTCCServiceAudioCapture com.kapybara.kapynotes 0 NULL
  grant "$db" kTCCServiceSpeechRecognition com.kapybara.kapynotes 0 NULL
  for client in "$python" /usr/bin/python3 /usr/bin/osascript /bin/bash; do
    grant "$db" kTCCServiceAccessibility "$client" 1 NULL
    grant "$db" kTCCServiceScreenCapture "$client" 1 NULL
    grant "$db" kTCCServiceAppleEvents "$client" 1 NULL 0 com.apple.systemevents
    for entry in "${apps[@]}"; do grant "$db" kTCCServiceAppleEvents "$client" 1 NULL 0 "${entry%%:*}"; done
  done
  echo "grants in $db:"
  sudo sqlite3 "$db" "SELECT service, client, auth_value FROM access WHERE service = 'kTCCServiceMicrophone';"
done
sudo killall tccd 2>/dev/null || true
sleep 8

# The call's sound plays on a speaker of its own; the microphone stays
# BlackHole, which mac_microphone.sh's voice feeds.
speaker="$(SwitchAudioSource -a -t output | grep -v 'BlackHole 2ch' | head -1 || true)"
[[ -n $speaker ]] && SwitchAudioSource -t output -s "$speaker" || echo 'no output but BlackHole' >&2

SENTENCES="$work/sentences.wav" FAR_CHROME="$far_chrome" FAR_CHROMEDRIVER="$far_driver" \
  nohup python3 "$here/driver.py" "$out" 47393 > "$out/driver.log" 2>&1 &
disown
for _ in $(seq 20); do curl -s -o /dev/null http://127.0.0.1:47393/ && break; sleep 0.5; done
curl -s http://127.0.0.1:47393/ && echo " on 127.0.0.1:47393"
