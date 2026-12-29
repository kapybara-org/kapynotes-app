#!/bin/bash
# One store screenshot for 1.37.0 (KAPY-301): sets the emulator's clock to
# Friday 8 January 2027 10:15 in Lisbon, its status bar to 10:15 with full
# signal and battery and no notifications, its system look to dark and a
# tablet's screen to landscape and its language to British English, then runs the shot in
# integration_test/store_shots_137_test.dart. The device's own screen lands
# as build/screenshots/<shot>-device.png.
#
#   tool/store_shots.sh <emulator serial> <shot>
#
# or every shot of a set in one run, with phone, tab10 or tab7 for <shot>.
#
# The emulator needs root (a google_apis image) to set its clock.
set -euo pipefail
device=$1
shot=$2
adb() { command adb -s "$device" "$@"; }

adb root >/dev/null
adb wait-for-device
# English as in Britain: weeks from Monday and a 24-hour clock, as in Lisbon.
if [ "$(adb shell getprop persist.sys.locale | tr -d '\r')" != en-GB ]; then
  adb shell "setprop persist.sys.locale en-GB; setprop ctl.restart zygote"
  sleep 20
  adb wait-for-device
  until adb shell cmd package list packages android >/dev/null 2>&1; do sleep 2; done
  # The system's own screens take a while longer after a restart; until
  # then they ask whether to wait for System UI.
  sleep 60
  adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null
fi
adb shell "settings put global auto_time 0; settings put global auto_time_zone 0;
  cmd alarm set-timezone Europe/Lisbon; settings put system time_12_24 24;
  date 010810152027.00 >/dev/null; cmd uimode night yes >/dev/null"

# A tablet lies on its side: turned a quarter from a screen that stands
# upright on its own (the 7"), not turned from one that lies down (the 10").
turn=0
case $shot in
  tab*)
    size=$(adb shell wm size | sed -n 's/^Physical size: //p' | tr -d '\r')
    [ "${size%x*}" -lt "${size#*x}" ] && turn=1 ;;
esac
adb shell "settings put system accelerometer_rotation 0; settings put system user_rotation $turn"

# One command at a time: sent together, System UI can draw Wi-Fi twice.
demo() {
  adb shell am broadcast -a com.android.systemui.demo -e command "$@" >/dev/null
  sleep 1
}
adb shell settings put global sysui_demo_allowed 1
# Out of demo mode and in again, so nothing a run before set stays on.
demo exit
sleep 1
demo enter
demo clock -e hhmm 1015
demo battery -e level 100 -e plugged false
demo network -e wifi show -e level 4 -e fully true
demo network -e mobile hide
demo notifications -e visible false
demo status -e volume hide -e bluetooth hide -e location hide -e alarm hide -e mute hide

# A slow first boot can leave "System UI isn't responding" over the screen.
anr() { adb shell dumpsys window windows | grep -q 'Application Not Responding'; }
if anr; then
  adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null
  sleep 3
fi

# Each run sets the clock back to 10:15, so the last run's log reads as newer
# than this one's: flutter drive would find its VM Service there.
adb shell am force-stop com.kapybara.kapynotes
adb logcat -c
adb forward --remove-all
case $shot in
  phone | tab10 | tab7) pick=(--dart-define=KAPYNOTES_STORE_SET="$shot"); files=("build/screenshots/$shot-"*-device.png) ;;
  *) pick=(--dart-define=KAPYNOTES_STORE_SHOT="$shot"); files=("build/screenshots/$shot-device.png") ;;
esac
rm -f "${files[@]}"
KAPYNOTES_DEVICE_SHOTS=$device flutter drive \
  --driver test_driver/integration_test.dart \
  --target integration_test/store_shots_137_test.dart -d "$device" \
  --dart-define=KAPYNOTES_SYNC=false \
  --dart-define=KAPYNOTES_TALK=false \
  --dart-define=KAPYNOTES_DEVICE_SHOTS="$device" \
  "${pick[@]}"
shopt -s nullglob
case $shot in
  phone | tab10 | tab7) files=("build/screenshots/$shot-"*-device.png) ;;
esac
test -s "${files[0]:-}"
if anr; then
  echo "A system dialog was over the screen; $shot needs taking again." >&2
  rm -f "${files[@]}"
  exit 1
fi
printf '%s\n' "${files[@]}"
