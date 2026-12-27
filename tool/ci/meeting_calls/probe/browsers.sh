#!/bin/bash
# One-off (KAPY-292): which process holds the microphone for each browser,
# what the audio server and the system call it, and whether its sound shows
# on its microphone only, with the output on the microphone's device (a
# headset) and on another (a Mac's speakers). Prints only.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
work="${RUNNER_TEMP:-$(mktemp -d)}/browsers"
mkdir -p "$work"
xcrun swiftc -O -o "$work/Probe" "$here/Probe.swift" || exit 1
brew install --cask brave-browser arc >/dev/null 2>&1 || echo 'could not install Brave or Arc'

user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
system_db="/Library/Application Support/com.apple.TCC/TCC.db"
grant() { # $1 app path
  local id req hex
  id="$(defaults read "$1/Contents/Info.plist" CFBundleIdentifier)"
  req="$(mktemp)"
  codesign -d -r- "$1" 2>/dev/null | sed -n 's/^.*designated => //p' | csreq -r- -b "$req" && hex="X'$(xxd -p "$req" | tr -d '\n')'" || hex=NULL
  for db in "$system_db" "$user_db"; do
    [[ -f $db ]] || continue
    sudo sqlite3 "$db" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('kTCCServiceMicrophone', '$id', 0, 2, 3, 1, $hex, 0, 'UNUSED', 0, $(date +%s));"
  done
  echo "granted $id"
}
browsers=()
for app in '/Applications/Safari.app' '/Applications/Google Chrome.app' '/Applications/Microsoft Edge.app' \
  '/Applications/Firefox.app' '/Applications/Brave Browser.app' '/Applications/Arc.app'; do
  if [[ -d $app ]]; then browsers+=("$app"); grant "$app"; else echo "not installed: $app"; fi
done
launchctl kickstart -k "gui/$(id -u)/com.apple.tccd" 2>/dev/null || true
sudo killall tccd 2>/dev/null || true
sleep 5

# Safari asks each site for the microphone; allow it for localhost.
open -a Safari about:blank; sleep 6; osascript -e 'quit app "Safari"' 2>/dev/null; sleep 2
for db in "$HOME/Library/Safari/PerSitePreferences.db" "$HOME/Library/Containers/com.apple.Safari/Data/Library/Safari/PerSitePreferences.db"; do
  if [[ -f $db ]]; then
    echo "Safari's site choices in $db: $(sqlite3 "$db" '.tables')"
    sqlite3 "$db" "INSERT OR REPLACE INTO preference_values (domain, preference, preference_value, timestamp) VALUES ('localhost', 'PerSitePreferencesMicrophone', 2, 0);" 2>&1
    sqlite3 "$db" "SELECT * FROM preference_values;" 2>&1 | head
  fi
done

cd "$here" && nohup python3 -m http.server 8123 --bind 127.0.0.1 > "$work/http.log" 2>&1 &
sleep 2
url='http://localhost:8123/call.html'
pkill -f "say -a" 2>/dev/null; pkill -f 'while true; do' 2>/dev/null

launch() { # $1 app path
  local name; name="$(basename "$1" .app)"
  case "$name" in
    Safari) open -a "$1" "$url" ;;
    Firefox)
      local profile="$work/firefox"; mkdir -p "$profile"
      cat > "$profile/user.js" <<JS
user_pref("media.navigator.permission.disabled", true);
user_pref("media.autoplay.default", 0);
user_pref("media.autoplay.blocking_policy", 0);
user_pref("browser.shell.checkDefaultBrowser", false);
user_pref("browser.aboutwelcome.enabled", false);
user_pref("datareporting.policy.dataSubmissionEnabled", false);
JS
      "$1/Contents/MacOS/firefox" -profile "$profile" -no-remote "$url" >/dev/null 2>&1 & ;;
    *) open -n -a "$1" --args --user-data-dir="$work/profile-$name" --no-first-run --no-default-browser-check \
         --use-fake-ui-for-media-stream --autoplay-policy=no-user-gesture-required "$url" ;;
  esac
}
other="$(SwitchAudioSource -a -t output | grep -v 'BlackHole 2ch' | head -1 || true)"
for out in 'BlackHole 2ch' "$other"; do
  SwitchAudioSource -t input -s 'BlackHole 2ch' >/dev/null
  SwitchAudioSource -t output -s "$out" >/dev/null
  for app in "${browsers[@]}"; do
    launch "$app"
    sleep 12
    "$work/Probe" 4 "$(basename "$app" .app), input BlackHole 2ch, output $out"
    screencapture -x "$work/$(basename "$app" .app)-$(echo "$out" | tr -cd 'A-Za-z').png" 2>/dev/null
    osascript -e "quit app \"$(basename "$app" .app)\"" 2>/dev/null
    sleep 2
    pkill -f "$app/Contents/" 2>/dev/null
    sleep 2
  done
done
echo "screenshots in $work"
