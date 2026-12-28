#!/bin/bash
# KAPY-301 trial branch only: the 1.39.2 App Store shots, then the Mac
# windows for the sign-off and the README, on one macOS runner, into build/store/<set>/.
set -u
status=0
mkdir -p build/store
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false

sets=${STORE_SETS:-iphone ipad mac}
for pair in "iphone:iPhone 17 Pro Max" "ipad:iPad Pro 13-inch (M5)"; do
  set_name=${pair%%:*}
  [[ " $sets " == *" $set_name "* ]] || continue
  type=${pair#*:}
  echo "::group::$set_name on $type"
  udid=$(xcrun simctl create "store-$set_name" "$type" com.apple.CoreSimulator.SimRuntime.iOS-27-2)
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" -b
  xcrun simctl spawn "$udid" defaults write -g AppleLanguages -array en-GB
  xcrun simctl spawn "$udid" defaults write -g AppleLocale -string en_GB
  xcrun simctl spawn "$udid" defaults write -g AppleICUForce24HourTime -bool true
  xcrun simctl spawn "$udid" defaults write com.apple.keyboard.ContinuousPath KeyboardContinuousPathEnabled -bool false
  xcrun simctl shutdown "$udid"
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" -b
  xcrun simctl ui "$udid" appearance dark
  xcrun simctl status_bar "$udid" override --time "10:15" --dataNetwork wifi --wifiMode active \
    --wifiBars 3 --cellularMode notSupported --batteryState discharging --batteryLevel 100
  # STORE_SHOT_<SET> (IPHONE, IPAD) takes that one shot and no other of
  # the set; STORE_PASSES_<SET> takes it more than once, each into pass-<n>/.
  upper=$(tr '[:lower:]' '[:upper:]' <<< "$set_name")
  shot_var=STORE_SHOT_$upper passes_var=STORE_PASSES_$upper
  shot=${!shot_var:-}
  passes=${!passes_var:-1}
  store_set=$set_name
  [[ -z $shot ]] || store_set=
  rm -rf build/ios/iphonesimulator/Runner.app
  built=false
  for try in 1 2 3; do
    if flutter build ios --simulator --debug --no-pub --target integration_test/phones.dart \
      --dart-define=KAPYNOTES_SYNC=false \
      --dart-define=KAPYNOTES_TALK=false \
      --dart-define=KAPYNOTES_DEVICE_SHOTS="$udid" \
      --dart-define=KAPYNOTES_PHONE_TEST_FILE="$RUNNER_TEMP/phone-test" \
      --dart-define=KAPYNOTES_STORE_SET="$store_set" \
      --dart-define=KAPYNOTES_STORE_SHOT="$shot"; then built=true; break; fi
    echo "::warning::the $set_name build failed on try $try"
    sleep 20
  done
  if ! $built; then status=1; continue; fi
  for _ in 1 2 3; do axe describe-ui --udid "$udid" >/dev/null && break; sleep 5; done
  if [[ $set_name == ipad ]]; then
    # The iPad on its side, as the tablets' shots are: the runner's Xcode
    # has no Simulator.app, so AXe sends the device orientation itself. And
    # the Mac's clock on the shots' day, Fri 8 Jan 2027, for the date the
    # iPad's status bar shows.
    axe --version || true
    axe rotate left --udid "$udid" || status=1
    sleep 8
    axe describe-ui --udid "$udid" | head -c 400 || true
    sudo systemsetup -setusingnetworktime off >/dev/null 2>&1 || true
    sudo date 010810152027 || status=1
    date
  fi
  for pass in $(seq 1 "$passes"); do
    rm -rf build/screenshots
    PHONE_APP=build/ios/iphonesimulator/Runner.app PHONE_TEST_FILE="$RUNNER_TEMP/phone-test" \
      PHONE_TESTS=store_shots_137 PHONE_FIRST_FILE_MINUTES=40 PHONE_FILE_MINUTES=12 \
      bash tool/ci/phone_screenshots.sh "$udid" || status=1
    out="build/store/$set_name"
    [[ $passes == 1 ]] || out="$out/pass-$pass"
    mkdir -p "$out"
    cp -R build/screenshots/. "$out/" 2>/dev/null
  done
  if [[ $set_name == ipad ]]; then
    sudo sntp -sS time.apple.com >/dev/null 2>&1 || sudo systemsetup -setusingnetworktime on >/dev/null 2>&1 || true
    date
  fi
  xcrun simctl shutdown "$udid"
  xcrun simctl delete "$udid"
  echo "::endgroup::"
done

if [[ " $sets " == *" mac "* ]]; then
echo "::group::the Mac window"
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to false' || true
rm -rf build/screenshots
KAPYNOTES_DEVICE_SHOTS=macos flutter drive --no-pub -d macos \
  --driver test_driver/integration_test.dart \
  --target integration_test/store_shots_137_test.dart \
  --dart-define=KAPYNOTES_SYNC=false \
  --dart-define=KAPYNOTES_DEVICE_SHOTS=macos \
  --dart-define=KAPYNOTES_STORE_SET=mac \
  --timeout=600 || status=1
mkdir -p build/store/mac
cp -R build/screenshots/. build/store/mac/ 2>/dev/null
echo "::endgroup::"
fi
ls -R build/store
exit "$status"
