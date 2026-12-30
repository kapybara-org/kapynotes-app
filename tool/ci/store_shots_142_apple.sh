#!/bin/bash
# KAPY-383 trial branch only, never merged: the screens inside the 1.42.0 store
# pictures on an iPhone 17 Pro Max, an iPad Pro 13-inch on its side and a Mac
# window (integration_test/store_shots_142_test.dart), in one macOS job, into
# build/store/{iphone,ipad,mac}/. The machine's clock reads Friday 8 January
# 2027 10:15 in Lisbon while each one is taken.
set -u
status=0
mkdir -p build/store
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
sudo systemsetup -settimezone Europe/Lisbon >/dev/null 2>&1 || true

# Builds need the real date; the captures need the story's.
story_clock() {
  sudo systemsetup -setusingnetworktime off >/dev/null 2>&1 || true
  sudo date 010810152027 >/dev/null || status=1
  date
}
real_clock() {
  sudo sntp -sS time.apple.com >/dev/null 2>&1 || true
  sudo systemsetup -setusingnetworktime on >/dev/null 2>&1 || true
  date
}

# Built under the real date, so only the captures run under the story's.
# $1 the set, $2 the device.
defines() {
  printf '%s\n' --target=integration_test/store_shots_142_test.dart \
    --dart-define=KAPYNOTES_SYNC=false \
    --dart-define=KAPYNOTES_DEVICE_SHOTS="$2" \
    --dart-define=KAPYNOTES_STORE_SET="$1"
}

landscape() {
  local w h
  w=$(sips -g pixelWidth "$1" 2>/dev/null | awk '/pixelWidth/ {print $2}')
  h=$(sips -g pixelHeight "$1" 2>/dev/null | awk '/pixelHeight/ {print $2}')
  [[ -n $w && -n $h && $w -gt $h ]]
}

# The iPad on its side: the runner's Xcode has no Simulator.app, so AXe sends
# the device orientation itself. A new simulator's displays can take many
# minutes to be readable, and it cannot be turned before that.
rotate() {
  local i
  for i in $(seq 1 60); do
    axe displays --udid "$1" >/dev/null 2>&1 && break
    sleep 15
  done
  for i in $(seq 1 20); do
    axe rotate left --udid "$1" && sleep 8 && return 0
    sleep 15
  done
  echo "::error::the iPad could not be turned"
  return 1
}

# $1 the set, $2 the device, $3 where the captures go, $4... extra drive args.
take() {
  local set_name=$1 device=$2 out=$3 try line args=()
  shift 3
  while read -r line; do args+=("$line"); done < <(defines "$set_name" "$device")
  for try in 1 2; do
    rm -rf build/screenshots
    story_clock
    local ok=true
    KAPYNOTES_DEVICE_SHOTS="$device" flutter drive --no-pub -d "$device" \
      --driver test_driver/integration_test.dart "${args[@]}" \
      --timeout=600 "$@" || ok=false
    real_clock
    mkdir -p "$out/try-$try"
    cp -R build/screenshots/. "$out/try-$try/" 2>/dev/null
    if [[ $set_name == ipad ]] && ! landscape "$out/try-$try/ipad-calendar-device.png"; then
      echo "::warning::the iPad was not on its side on try $try"
      ok=false
      rotate "$device"
    fi
    $ok && return 0
    echo "::warning::the $set_name captures failed on try $try"
  done
  status=1
}

for pair in "ipad:iPad Pro 13-inch (M5)"; do
  set_name=${pair%%:*}
  type=${pair#*:}
  echo "::group::$set_name on $type"
  udid=$(xcrun simctl create "store-$set_name" "$type" com.apple.CoreSimulator.SimRuntime.iOS-27-2)
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" -b
  xcrun simctl spawn "$udid" defaults write -g AppleLanguages -array en-GB
  xcrun simctl spawn "$udid" defaults write -g AppleLocale -string en_GB
  xcrun simctl spawn "$udid" defaults write -g AppleICUForce24HourTime -bool true
  xcrun simctl spawn "$udid" defaults write com.apple.keyboard.ContinuousPath KeyboardContinuousPathEnabled -bool false
  if [[ $set_name == ipad ]]; then
    # Full Screen Apps: in windows an app carries a resize grip and its name.
    xcrun simctl spawn "$udid" defaults write com.apple.springboard SBMedusaMultitaskingEnabled -bool false
    xcrun simctl spawn "$udid" defaults write com.apple.springboard SBChamoisWindowingEnabled -bool false
  fi
  xcrun simctl shutdown "$udid"
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" -b
  xcrun simctl ui "$udid" appearance light
  cellular=(--cellularMode active --cellularBars 4 --operatorName '')
  [[ $set_name == ipad ]] && cellular=(--cellularMode notSupported)
  xcrun simctl status_bar "$udid" override --time "10:15" --dataNetwork wifi --wifiMode active \
    --wifiBars 3 "${cellular[@]}" --batteryState discharging --batteryLevel 100
  built=()
  while read -r line; do built+=("$line"); done < <(defines "$set_name" "$udid")
  rm -rf build/ios/iphonesimulator/Runner.app
  if flutter build ios --simulator --debug --no-pub "${built[@]}"; then
    if [[ $set_name == ipad ]]; then rotate "$udid" || status=1; fi
    take "$set_name" "$udid" "build/store/$set_name" \
      --use-application-binary build/ios/iphonesimulator/Runner.app
  else
    status=1
  fi
  xcrun simctl shutdown "$udid"
  xcrun simctl delete "$udid"
  echo "::endgroup::"
done

echo "::group::the Mac window"
defaults write -g AppleLanguages -array en-GB
defaults write -g AppleLocale -string en_GB
defaults write -g AppleICUForce24HourTime -bool true
clang -fobjc-arc -framework Foundation -framework CoreGraphics \
  tool/ci/virtual_display.m -o "$RUNNER_TEMP/virtual-display" || status=1
"$RUNNER_TEMP/virtual-display" 1680 1050 > "$RUNNER_TEMP/virtual-display.log" 2>&1 &
display_pid=$!
sleep 10
cat "$RUNNER_TEMP/virtual-display.log"
system_profiler SPDisplaysDataType
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to false' || true
built=()
while read -r line; do built+=("$line"); done < <(defines mac macos)
flutter build macos --debug --no-pub "${built[@]}" || status=1
take mac macos build/store/mac
kill "$display_pid" 2>/dev/null
echo "::endgroup::"

find build/store -name '*.png' | while read -r png; do
  echo "$png $(sips -g pixelWidth -g pixelHeight "$png" | awk '/pixel/ {printf "%s ", $2}')"
done
exit "$status"
