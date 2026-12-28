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
cp "$here/../../meeting_film/Pointer.swift" "$work/main.swift"
xcrun swiftc -O -o "$work/pointer" "$work/main.swift" || exit 1
codesign --force -s - "$work/pointer"
pointer="$work/pointer"
brew install --cask brave-browser >/dev/null 2>&1 || echo 'could not install Brave'
brew install --cask arc >/dev/null 2>&1 || echo 'could not install Arc'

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
  # Opened from Homebrew's download, a browser waits on "downloaded from the
  # Internet" before it opens.
  if [[ -d $app ]]; then browsers+=("$app"); grant "$app"; sudo xattr -dr com.apple.quarantine "$app" 2>/dev/null
  else echo "not installed: $app"; fi
done
for c in "$pointer" /usr/sbin/screencapture /bin/bash; do
  for service in kTCCServiceScreenCapture kTCCServiceAccessibility kTCCServicePostEvent; do
    sudo sqlite3 "$system_db" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified) VALUES ('$service', '$c', 1, 2, 3, 1, NULL, 0, 'UNUSED', 0, $(date +%s));"
  done
done
launchctl kickstart -k "gui/$(id -u)/com.apple.tccd" 2>/dev/null || true
sudo killall tccd 2>/dev/null || true
sleep 5


cd "$here" && nohup python3 -m http.server 8123 --bind 127.0.0.1 > "$work/http.log" 2>&1 &
sleep 2
url='http://localhost:8123/call.html'
pkill -f "say -a" 2>/dev/null; pkill -f 'while true; do' 2>/dev/null

# Runs "$@" for at most 30 s, so a prompt nobody answers can't hold the job.
within() { "$@" & local pid=$!; ( sleep 30; kill -9 $pid 2>/dev/null ) & local guard=$!; wait $pid; kill $guard 2>/dev/null; }

launch() { # $1 app path
  local name; name="$(basename "$1" .app)"
  case "$name" in
    Safari)
      within open -a "$1" "$url"
      # Safari asks the site for the microphone: Allow, the button above
      # "Never for This Website" (the title says Allow too).
      # A first launch on a fresh runner can take longer than 10 s.
      at="$(within "$pointer" find 'Never for' 25)"
      echo "Safari's question: ${at:-none}"
      if [[ $at =~ ^([0-9]+)\ ([0-9]+)$ ]]; then
        within "$pointer" click "${BASH_REMATCH[1]}" "$((BASH_REMATCH[2] - 34))"
      else
        within screencapture -x -m "$work/safari-question.png"
        echo "Safari's screen reads: $(within "$pointer" ocr "$work/safari-question.png" | cut -f2-)"
      fi
      # The page says "capturing" once it has the microphone.
      echo "Safari's page: $(within "$pointer" find capturing 10)" ;;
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
    *) within open -n -a "$1" --args --user-data-dir="$work/profile-$name" --no-first-run --no-default-browser-check \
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
    within screencapture -x "$work/$(basename "$app" .app)-$(echo "$out" | tr -cd 'A-Za-z').png" 2>/dev/null
    pkill -f "$app/Contents/" 2>/dev/null
    pkill -f 'com.apple.WebKit' 2>/dev/null
    sleep 2
  done
done
echo "screenshots in $work"
