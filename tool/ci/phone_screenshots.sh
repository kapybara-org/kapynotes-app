#!/bin/bash
# The phone integration tests under flutter drive on one device, with their
# screenshots saved to build/screenshots:
#
#   bash tool/ci/phone_screenshots.sh <device id>
#
# With --check in place of a device id, it only checks PHONE_TESTS's names and
# that integration_test/phones.dart has an entry for every test below.
#
# A shot a test takes with device: true is also read off the device's own
# screen, keyboard included, as build/screenshots/<name>-device.png.
#
# On an Android device, phone_bar_android runs last, with the system's
# navigation switched to three buttons for it and back afterwards, so the bar
# is seen clear of those buttons too.
#
# Every test file runs even when one fails, and the script exits 1 if any did.
# A test that hangs is stopped after 10 minutes (phone_share, which on an
# iPhone shares through Photos' and Safari's sheets, after 18), with a
# screenshot of where.
# A file that is still running after PHONE_FILE_MINUTES (20 by default; the
# first file, which pays for the cold build, PHONE_FIRST_FILE_MINUTES, 35) is
# stopped with everything it started, counts as failed, and the next file runs.
# phone_share's file limit is never under its 18 minutes, plus 2.
# A file that hangs is stopped sooner, with a screenshot of where, and runs
# once more:
# - its app hasn't connected PHONE_LAUNCH_SECONDS (150) after its launch, which
#   is when flutter drive starts on a PHONE_APP build, or when it installs the
#   app it built: the slowest healthy launch took 96 on an iPhone and 13 on an
#   emulator. A flutter drive that gives up on the app ("Error waiting for a
#   debug connection") counts too;
# - or its app connected and then nothing new reached the log for
#   PHONE_STALL_SECONDS (240), since phone_recording_away's locked recording
#   is quiet for up to 163.
# A file that hangs on both runs fails the run with a FAIL line saying which
# way it hung. A build that hangs is stopped only at the file's limit.
#
# Each file's runs, with when each started, connected and ended and how, go
# to build/screenshots/phone-progress.txt as they happen, so a job stopped
# mid-run still shows which file it was on.
# PHONE_REPEAT (1) runs each file that many times in a row, for a test that
# must hold every time, and then nothing is filmed: a simulator filming is
# slow, and a run that counts must not lean on it.
# PHONE_TESTS, when set, names the only tests to run, such as
# `phone_recording_away`, for a run that checks one test. A name that isn't
# one of the phone tests below fails the run, so a typo, or a desktop test
# this script never drives, can't run nothing and pass.
# Every file run again is listed in the job summary; a test that ran and
# failed is never run again.
# A file the script stops, whatever the reason (the app never connected, went
# quiet, could not be reached through its VM Service, or ran past its limit),
# never counts as passed, even when flutter drive exits 0 as it's stopped: it
# counts as failed, and the one run again that a hang or an emulator-spoiled
# file gets is its only one. A file whose last run was stopped is named in a
# FAIL line, in the job summary and in the progress file, with why.
# PHONE_APP, when set, names an app already built from
# integration_test/phones.dart, as Phones' iOS and Android jobs build it: each
# file then runs on that build instead of building one of its own, after the
# script tells that build which test to run. On an iPhone simulator it writes
# the name to PHONE_TEST_FILE, the file that build reads; on an emulator it sets
# the system property debug.kapynotes.phone_test, which the build reads.
#
# On an Android emulator, the script also watches for an emulator gone bad,
# rather than a test, and replaces it (KAP-908). It judges the emulator:
# - unhealthy when the app's log says "Ignoring showSoftInput() … is not
#   served" PHONE_NOT_SERVED_LIMIT (10) times in one file, which stops the
#   file there: a healthy emulator says it at most 4 times in a file and never
#   in the first, while one that booted unhealthy said it 23 to 29 times in
#   the first file, and its keyboard never came up after that. Also when,
#   before a file starts, a dialog of Android's saying something isn't
#   responding or has stopped holds the focus; one of the app's own is the
#   app hanging, so it's left to the tests;
# - lost when it was offline before a file or went offline mid-file
#   ("device offline"): an emulator that drops once drops again, and adb
#   coming back doesn't stop it (1.35.44, KAP-908).
# Either way the emulator is shut down and a fresh one booted, wiped, with
# PHONE_EMULATOR_OPTIONS, as the step first booted it, at most
# PHONE_EMULATOR_RESTARTS (2) times, and each restart goes in the job summary.
# Before the first file, and each time it judges the emulator bad, the script
# logs what holds the emulator's focus, its last ANRs and the runner's load.
# When, during a file, the app's own "Kapy Notes isn't responding" dialog holds
# the focus over an ANR Android has newly recorded for the app, the script
# saves the screen, /data/anr (read through the image's su, so adbd and
# flutter drive's connection stay up) and the device's log in
# build/screenshots/anr-<file>-<n>, says what that ANR was and where the app's
# main thread was, from the app's own trace, in one warning and in the job
# summary, and presses Wait. A file whose app hasn't come back
# PHONE_ANR_SECONDS (60) after Wait is stopped and counts as failed; one that
# passes anyway gets a warning saying so. The same dialog with no new ANR
# behind it is Android showing an old one again: after Wait on an input ANR it
# shows it every five seconds until that process's input resumes, which never
# comes once the app came back before the dialog showed, not even after the
# process is gone. That is logged once, not counted, and closed with Close app
# when its process has gone, or Wait while it still runs.
# A file whose app the run lost touch with while the emulator stayed online
# (its VM Service refused, never answered or disappeared) gets adb restarted
# instead. A VM Service that isn't answering is given up on within about a
# minute and a half instead of after the file's whole limit.
# A file the emulator spoiled runs once more if none of its tests failed and
# fewer than PHONE_RETRY_MINUTES (0 by default) have gone by, and counts as
# failed unless that run passes. A file whose app logged "All tests passed!"
# and then lost only the results counts as passed, with a warning that its
# Flutter screenshots are missing, unless the script had stopped it. A file
# with a failing test is never run again, whatever the emulator did.
# The run ends at once with an "Unhealthy emulator" or "Lost emulator" error,
# so a rerun can get another runner, when the emulator goes bad after its last
# restart, goes bad once any file has failed, or a fresh one hasn't booted
# PHONE_BOOT_SECONDS (300) after a restart.
#
# Once the tests are over, the script shuts the emulator down itself and
# exits with the tests' result. An emulator whose processes are still running
# PHONE_SHUTDOWN_SECONDS (60) after it was told to shut down is killed, since
# the step that started it waits for them all to end. The step also waits for
# the script's output to close, so nothing the script starts may keep it open:
# the adb server a restart leaves running is started without it, and a tee
# still held open 10 seconds after the tests is stopped (KAP-557).
set -u

device=$1
status=0
export KAPYNOTES_DEVICE_SHOTS=$device

android=false
if [[ $device == emulator-* ]]; then android=true; fi
retry_until=$(( SECONDS + ${PHONE_RETRY_MINUTES:-0} * 60 ))
served_limit=${PHONE_NOT_SERVED_LIMIT:-10}
restarts=0
log=$(mktemp)
progress=build/screenshots/phone-progress.txt
limit=$(( ${PHONE_FIRST_FILE_MINUTES:-35} * 60 ))
launch=${PHONE_LAUNCH_SECONDS:-150}
stall=${PHONE_STALL_SECONDS:-240}
anr_seconds=${PHONE_ANR_SECONDS:-60}
anrs=0 anr_known=0 anr_pid= anr_when= anr_mark= reshown=0 wait_bounds= close_bounds=
stopped_files=

wanted() {
  [[ -z ${PHONE_TESTS:-} || " $PHONE_TESTS " == *" $1 "* ]]
}

tests=(phone_v2 phone_back phone_format_bar phone_sharing phone_home kapy_ask_box phone_ask_bar phone_notebooks_sidebar kapy_ai_sheet kapy_ai_notice phone_keyboard phone_cursor phone_tasks phone_note_page phone_when phone_about phone_note_swipe phone_trash phone_voice_chip phone_card_move phone_voice_window phone_time_line phone_video phone_video_shrink ai_media_native phone_camera phone_page_turn phone_glass_motion phone_recap_story phone_note_open phone_pinch phone_recap_rail phone_update_notice phone_calendar phone_link phone_tab_swipe link_pill_emoji phone_share)
phone_tests=" ${tests[*]} phone_reminders_refused phone_reminders phone_talk phone_remove_noise phone_recording_away phone_bar_android phone_upright "
picked=
set -f
for name in ${PHONE_TESTS:-}; do
  if [[ $phone_tests != *" $name "* ]]; then
    echo "::error::PHONE_TESTS names $name, which isn't a phone test:$phone_tests"
    exit 1
  fi
  picked+=" $name"
done
set +f
if [[ -n ${PHONE_TESTS:-} && -z $picked ]]; then
  echo "::error::PHONE_TESTS names no test"
  exit 1
fi
PHONE_TESTS=$picked
if (( ${PHONE_REPEAT:-1} > 1 )); then export KAPYNOTES_NO_RECORDING=1; fi
if [[ $device == --check ]]; then
  map=$(dirname "$0")/../../integration_test/phones.dart
  for name in $phone_tests; do
    if ! grep -q "'$name':" "$map"; then
      echo "::error::$map has no entry for $name, which this script drives"
      exit 1
    fi
  done
  exit 0
fi
if [[ ${PHONE_APP:-} == *.app && $PHONE_TESTS == " phone_link" ]]; then
  python3 - <<'PY' || echo "::warning::Could not measure the native reader"
import json, subprocess, tempfile
from pathlib import Path
with tempfile.TemporaryDirectory() as tmp:
    out = Path(tmp)
    hook = next(p for p in Path('.dart_tool/hooks_runner/flutter_zxing').glob('*/input.json')
                if 'iphonesimulator' in p.read_text() and 'arm64' in p.read_text())
    config = json.loads(hook.read_text())
    code = config['config']['extensions']['code_assets']
    def measure(sdk, metadata):
        binary = json.loads(metadata.read_text())['assets'][0]['encoding']['file']
        stripped = out / sdk
        subprocess.run(['xcrun', 'strip', '-S', '-x', '-o', stripped, binary], check=True)
        subprocess.run(['file', stripped], check=True)
        print('Stripped fzx', sdk, stripped.stat().st_size, 'bytes', flush=True)
    measure('iphonesimulator', hook.with_name('output.json'))
    code['ios']['target_sdk'] = 'iphoneos'
    code['target_architecture'] = 'arm64'
    config['config']['linking_enabled'] = True
    config['out_dir_shared'] = str(out / 'shared') + '/'
    config['out_file'] = str(out / 'output.json')
    (out / 'input.json').write_text(json.dumps(config))
    with (out / 'measure.log').open('w') as log:
        subprocess.run(['dart', hook.with_name('hook.dill'), f'--config={out}/input.json'],
                       stdout=log, stderr=log, check=True)
    measure('iphoneos', out / 'output.json')
PY
fi
mkdir -p build/screenshots
: > "$progress"

# flutter drive's output reaches the job's log and $log through one tee in the
# script's own process group. On Linux, a tee in each run's group would die
# with a run that's stopped, taking with it what flutter drive says on the way
# out, such as "Error waiting for a debug connection".
exec 3> >(tee -a "$log")
tee_pid=$!

# Adds a line to the progress file, after the time.
note() {
  echo "$(date -u +%H:%M:%S) $*" >> "$progress"
}

# The emulator's processes, the emulator itself and those it started: those
# running a program from the Android SDK's emulator folder.
emulator_pids() {
  local sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
  [[ -n $sdk ]] && sdk=$(cd "$sdk" 2>/dev/null && pwd -P) || return 0
  find /proc -mindepth 2 -maxdepth 2 -name exe -lname "$sdk/emulator/*" 2>/dev/null | cut -d/ -f3
}

# Shuts the emulator down, killing whatever of it still runs
# PHONE_SHUTDOWN_SECONDS (60) after it was told to, and fails if it had to.
stop_emulator() {
  local pids= waited=0
  [[ -n $(emulator_pids) ]] || return 0
  timeout 20 adb -s "$device" emu kill >/dev/null 2>&1
  while pids=$(emulator_pids); [[ -n $pids ]] && (( waited < ${PHONE_SHUTDOWN_SECONDS:-60} )); do
    sleep 1
    waited=$(( waited + 1 ))
  done
  [[ -z $pids ]] && return 0
  kill -KILL $pids 2>/dev/null
  for (( waited = 0; waited < 10; waited++ )); do
    [[ -z $(emulator_pids) ]] && break
    sleep 1
  done
  return 1
}

# Shuts the emulator down, then ends the run with code $1.
finish() {
  if $android && ! stop_emulator; then
    echo "::warning::the emulator was still running ${PHONE_SHUTDOWN_SECONDS:-60} seconds after the tests, so it was killed"
    note "the emulator didn't shut down, so it was killed"
  fi
  exec 3>&-
  for (( waited = 0; waited < 10; waited++ )); do
    kill -0 "$tee_pid" 2>/dev/null || break
    sleep 1
  done
  if kill -0 "$tee_pid" 2>/dev/null; then
    echo "::warning::something the tests started still held their log open after they ended, so its tee was stopped"
    kill "$tee_pid" 2>/dev/null
  fi
  if [[ -n $stopped_files ]]; then
    echo "::error::the run failed with files the script had to stop: ${stopped_files//$'\n'/; }"
    note "stopped files: ${stopped_files//$'\n'/; }"
    {
      echo "### Files the run stopped, which count as failed"
      sed 's/^/- /' <<< "$stopped_files"
    } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
  fi
  note "done, exit $1"
  exit "$1"
}

# Stops file $1's run, process group $2, with a screenshot of where it got to.
# The shot is put off to one side, in a group of its own: a device stuck
# enough to hang the app can hang the shot too.
stop() {
  set -m
  if $android || adb -s "$device" get-state >/dev/null 2>&1; then
    adb -s "$device" exec-out screencap -p > "build/screenshots/$1-stopped.png" &
  else
    xcrun simctl io "$device" screenshot "build/screenshots/$1-stopped.png" >/dev/null &
  fi
  local shot=$!
  set +m
  kill -TERM -- "-$2" 2>/dev/null
  local waited
  for (( waited = 0; waited < 15; waited++ )); do
    kill -0 -- "-$2" 2>/dev/null || kill -0 -- "-$shot" 2>/dev/null || break
    sleep 1
  done
  kill -KILL -- "-$2" "-$shot" 2>/dev/null
}

# Records that file $1's last run was stopped for reason $2, and so counts as
# failed, for the line that finishes the run.
stopped_fail() {
  stopped_files+="${stopped_files:+$'\n'}$1_test.dart ($2)"
}

# What a hang of kind $1 was, for the warning and FAIL lines.
hang_said() {
  case $1 in
    launch) echo "the app never connected" ;;
    stall) echo "the app connected, then stalled with nothing new in the log for $stall seconds" ;;
  esac
}

# What a bad emulator of kind $1 is called in the lines about it.
emulator_said() {
  case $1 in
    unhealthy) echo "Unhealthy emulator" ;;
    lost) echo "Lost emulator" ;;
  esac
}

# A dialog of Android's own, not the app's, saying something isn't responding
# or has stopped, when one holds the emulator's focus.
system_dialog() {
  timeout 15 adb -s "$device" shell dumpsys window 2>/dev/null | tr -d '\r' |
    grep -m1 'mCurrentFocus=' |
    grep -oE '(Application Not Responding|Application Error): [A-Za-z0-9_.:]+' |
    grep -v 'com\.kapybara\.kapynotes'
}

# Whether the app's own "isn't responding" dialog holds the emulator's focus.
app_dialog() {
  timeout 15 adb -s "$device" shell dumpsys window 2>/dev/null | tr -d '\r' |
    grep -m1 'mCurrentFocus=' | grep -q 'Application Not Responding: com\.kapybara\.kapynotes'
}

# Whether the app takes input again: Android's live input connections, the
# first Connections list (a later one is the dispatcher as it was at the last
# ANR), mark none of the app's windows unresponsive.
app_responsive() {
  ! timeout 15 adb -s "$device" shell dumpsys input 2>/dev/null | tr -d '\r' | awk '
    /^  Connections:/ { n++; next }
    n == 1 && /^  [^ ]/ { exit }
    n == 1 && /com\.kapybara\.kapynotes\// && /responsive=false/ { hung = 1 }
    END { exit !hung }'
}

# When Android's newest ANR of the app's was, from am_anr in the events
# log, which it writes before the dialog shows; empty if none is there.
app_anr_mark() {
  timeout 15 adb -s "$device" logcat -d -b events 2>/dev/null | tr -d '\r' |
    grep -E 'am_anr *: *\[[0-9]+,[0-9]+,com\.kapybara\.kapynotes,' | tail -1 | cut -d' ' -f1-2
}

# How many ANRs Android has recorded for the app, in its drop box, which
# keeps them past the log's reach but writes them after the dialog shows;
# empty if it can't be read.
app_anrs() {
  local listed
  listed=$(timeout 30 adb -s "$device" shell dumpsys dropbox --print data_app_anr 2>/dev/null) || return 0
  tr -d '\r' <<< "$listed" | grep -c '^Process: com\.kapybara\.kapynotes$'
}

# Saves what the app's "isn't responding" dialog at file $1 left behind in
# build/screenshots/anr-$1-$2, and says what the ANR was and where the app's
# main thread was, from the newest trace of the app's own: another app's ANR
# may be newer.
anr_evidence() {
  local dir=build/screenshots/anr-$1-$2 trace when subject main
  mkdir -p "$dir"
  timeout 30 adb -s "$device" exec-out screencap -p > "$dir/screen.png" 2>/dev/null
  timeout 60 adb -s "$device" exec-out su 0 tar -cf - -C /data anr 2>/dev/null | tar -xf - -C "$dir" 2>/dev/null
  timeout 30 adb -s "$device" shell dumpsys dropbox --print data_app_anr > "$dir/dropbox-anr.txt" 2>/dev/null
  timeout 30 adb -s "$device" logcat -d -t 5000 -b main,system,events,crash > "$dir/logcat.txt" 2>/dev/null
  trace=$(grep -lx 'Cmd line: com\.kapybara\.kapynotes' $(ls -t "$dir"/anr/anr_* 2>/dev/null) /dev/null 2>/dev/null | head -1)
  [[ -n $trace ]] || trace=$dir/dropbox-anr.txt
  anr_pid=$(tr -d '\r' < "$trace" | grep -m1 -oE '^(----- pid|PID:) [0-9]+' | grep -oE '[0-9]+$')
  when=$(grep -oE 'anr_[0-9]{4}(-[0-9]{2}){5}' <<< "$trace" | cut -d- -f4-6 | tr - :)
  [[ -n $when ]] || when=$(grep -m1 -oE '^Timestamp: [0-9-]+ [0-9:]{8}' "$trace" 2>/dev/null | cut -d' ' -f3)
  when=${when:-$(date -u +%H:%M:%S)}
  anr_when=$when
  subject=$(grep -m1 '^Subject: ' "$trace" 2>/dev/null | cut -c10- | sed 's/ (.*//' | tr -d '\r')
  main=$(tr -d '\r' < "$trace" 2>/dev/null | awk '
    /^"main" / { state = $NF; on = 1; next }
    on && /^  (at |native: )/ { sub(/^ +(at )?/, ""); frames = frames (n++ ? " < " : "") $0; if (n == 2) exit }
    on && /^$/ { exit }
    /^sysTid=/ && !wchan { wchan = $2 }
    END {
      if (state) print state (frames ? ", in " frames : "")
      else if (wchan) print "stuck in the kernel at " wchan
    }')
  echo "::warning::Kapy Notes isn't responding at $1_test.dart, $when UTC: ${subject:-no reason recorded}. Its main thread: ${main:-not in the trace}. Saved in anr-$1-$2; pressing Wait"
  echo "- Kapy Notes wasn't responding at $1_test.dart ($when UTC): ${subject:-no reason recorded}. Main thread: ${main:-not in the trace}. See anr-$1-$2 in the screenshots" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
}

# Presses Wait, or with $1 close, Close app, on the app's "isn't responding"
# dialog. Its buttons are found once, with uiautomator, which turns the
# phone's accessibility on for a while, and with it the app's semantics, so a
# test ending then fails with "A SemanticsHandle was active"; after that the
# dialog, which looks the same each time, is tapped where they were, once
# it's seen to be still up.
press_wait() {
  local bounds dump
  if [[ -z $wait_bounds ]]; then
    timeout 30 adb -s "$device" shell uiautomator dump /sdcard/anr-dialog.xml >/dev/null 2>&1
    dump=$(timeout 15 adb -s "$device" shell cat /sdcard/anr-dialog.xml 2>/dev/null | tr -d '\r')
    wait_bounds=$(grep -oE 'resource-id="android:id/aerr_wait"[^>]*bounds="[^"]*"' <<< "$dump" | grep -oE 'bounds="[^"]*"')
    close_bounds=$(grep -oE 'resource-id="android:id/aerr_close"[^>]*bounds="[^"]*"' <<< "$dump" | grep -oE 'bounds="[^"]*"')
  elif ! app_dialog; then
    return 0
  fi
  bounds=$wait_bounds
  if [[ ${1:-} == close ]]; then bounds=$close_bounds; fi
  [[ $bounds =~ \[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\] ]] || return 1
  timeout 15 adb -s "$device" shell input tap \
    $(( (BASH_REMATCH[1] + BASH_REMATCH[3]) / 2 )) $(( (BASH_REMATCH[2] + BASH_REMATCH[4]) / 2 ))
}

# Watches file $1's run for the app's own "isn't responding" dialog: saves
# what it left behind, presses Wait, and notes when the app comes back.
# Fails once the app hasn't come back PHONE_ANR_SECONDS after Wait.
anr_watch() {
  local known mark
  if app_dialog; then
    known=$(app_anrs) mark=$(app_anr_mark)
    # Only a dialog this script has pressed Wait on can come back, and a new
    # ANR is in the events log by the time its dialog shows, if not yet in
    # the drop box; one old enough to have left the log is judged by the box.
    if [[ -n $anr_pid && -n $known && ( -z $mark || $mark == "$anr_mark" ) ]] && (( known <= anr_known )); then
      reshown=$(( reshown + 1 ))
      if (( reshown == 1 )); then
        echo "::warning::Android showed Kapy Notes' \"isn't responding\" dialog again at $1_test.dart for the ANR at ${anr_when:-an earlier time}, with no new ANR recorded. It does that after Wait until the app's input resumes; later showings go uncounted"
        echo "- Android showed Kapy Notes' \"isn't responding\" dialog again for the ANR at ${anr_when:-an earlier time} with no new ANR recorded; those showings weren't counted" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
      fi
      if [[ -n $anr_pid && " $(timeout 15 adb -s "$device" shell pidof com.kapybara.kapynotes 2>/dev/null | tr -d '\r') " != *" $anr_pid "* ]]; then
        press_wait close || echo "::warning::found no Close app button on the old \"isn't responding\" dialog"
        note "$1_test.dart: an old \"isn't responding\" dialog shown again, its app gone, Close app pressed"
      else
        press_wait || echo "::warning::found no Wait button on the old \"isn't responding\" dialog"
        note "$1_test.dart: an old \"isn't responding\" dialog shown again, Wait pressed"
      fi
      return 0
    fi
    if [[ -n $known ]] && (( known > anr_known )); then anr_known=$known; else anr_known=$(( anr_known + 1 )); fi
    anr_mark=$mark
    if [[ -z $anr_at ]]; then
      anrs=$(( anrs + 1 )) anr_seen=$(( anr_seen + 1 ))
      anr_evidence "$1" "$anrs"
      press_wait || echo "::warning::found no Wait button on Kapy Notes' \"isn't responding\" dialog"
      anr_at=$SECONDS
      note "$1_test.dart: Kapy Notes wasn't responding (anr-$1-$anrs), Wait pressed"
      return 0
    fi
  elif [[ -n $anr_at ]] && app_responsive; then
    echo "Kapy Notes came back $(( SECONDS - anr_at )) seconds after Wait"
    note "$1_test.dart: Kapy Notes came back after Wait"
    anr_at=
  fi
  [[ -z $anr_at ]] || (( SECONDS - anr_at < anr_seconds ))
}

# What the emulator and the runner looked like, for the log.
emulator_state() {
  local focus anrs
  focus=$(timeout 10 adb -s "$device" shell dumpsys window 2>/dev/null | tr -d '\r' | grep -m1 -oE 'mCurrentFocus=.*')
  anrs=$(timeout 10 adb -s "$device" logcat -d -b events 2>/dev/null | grep -oE 'am_anr *: *\[[^]]*\]' | tail -3 | tr '\n' ' ')
  echo "The emulator's focus: ${focus:-unknown}. Its last ANRs: ${anrs:-none}. The runner's load: $(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null || echo unknown)"
}

# Ends the run on a bad emulator of kind $1, unhealthy or lost, for reason $2.
emulator_fail() {
  local said
  said=$(emulator_said "$1")
  echo "::error::$said: $2. The run ends here, so rerun the android job to get another runner"
  echo "- $said: $2. The run ended there" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
  note "$said: $2"
  status=1
  finish 1
}

# Shuts the emulator down and boots a fresh one, wiped, as the step first
# booted it, or ends the run if it can't.
restart_emulator() {
  local sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}} began=$SECONDS
  restarts=$(( restarts + 1 ))
  # A wiped emulator has no ANRs recorded and no old dialog to show again.
  anr_known=0 anr_pid= anr_mark=
  if [[ -z $sdk || ! -x $sdk/emulator/emulator ]]; then
    emulator_fail lost "there is no emulator at \$ANDROID_HOME/emulator to restart"
  fi
  stop_emulator || echo "the emulator didn't shut down, so it was killed"
  adb kill-server >/dev/null 2>&1
  adb start-server >/dev/null 2>&1 3>&-
  note "emulator restart $restarts"
  # Its output goes to a file of its own: the step waits for its own output
  # to close, which an emulator left running would keep open.
  "$sdk/emulator/emulator" -port "${device#emulator-}" -avd "${PHONE_AVD:-test}" ${PHONE_EMULATOR_OPTIONS:-} -wipe-data \
    > "build/screenshots/emulator-restart-$restarts.log" 2>&1 < /dev/null 3>&- &
  until [[ $(timeout 10 adb -s "$device" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r') == 1 ]]; do
    if (( SECONDS - began >= ${PHONE_BOOT_SECONDS:-300} )); then
      emulator_fail lost "a fresh emulator hadn't booted ${PHONE_BOOT_SECONDS:-300} seconds after restart $restarts"
    fi
    sleep 2
  done
  timeout 30 adb -s "$device" shell input keyevent 82 >/dev/null 2>&1
  echo "A fresh emulator booted in $(( SECONDS - began )) seconds"
  note "a fresh emulator booted in $(( SECONDS - began )) s"
}

# The emulator went bad, as kind $1 (unhealthy or lost), at file $2, for
# reason $3. A fresh one replaces it, unless the run has already failed or
# used its restarts, which ends the run.
emulator_bad() {
  local said most=${PHONE_EMULATOR_RESTARTS:-2} s=s
  said=$(emulator_said "$1")
  emulator_state
  if (( restarts >= most )); then
    (( restarts == 1 )) && s=
    emulator_fail "$1" "$3 at $2_test.dart, after $restarts restart$s"
  fi
  if (( status )); then
    emulator_fail "$1" "$3 at $2_test.dart, after the run had already failed"
  fi
  echo "::warning::$said at $2_test.dart: $3. Booting a fresh emulator (restart $(( restarts + 1 )) of $most)"
  echo "- $said at $2_test.dart: $3. A fresh emulator replaced it" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
  restart_emulator
}

# Whether a test failed in the run in $log.
failed_test() {
  grep -qE '\[E\]|Some tests failed' "$log"
}

# Whether the run in $log lost touch with the app without the emulator going
# offline: its VM Service refused, never answered or disappeared.
app_lost() {
  grep -qE 'Exception attempting to connect to the VM Service|unusually long time to connect|Service has disappeared' "$log"
}

# Restarts the adb server and gives it a minute to find the emulator again.
# The server it starts must not hold the step's output open, so it gets no
# descriptor 3 (KAP-557).
restart_adb() {
  adb kill-server >/dev/null 2>&1
  adb start-server >/dev/null 2>&1 3>&-
  timeout 60 adb -s "$device" wait-for-device >/dev/null 2>&1
}

drive() {
  wanted "$1" || return 0
  local tries=0 code target=integration_test/$1_test.dart built=() first_hang=
  local test_seconds=600 least=0
  # Only an iPhone's phone_share shares through Photos' and Safari's sheets.
  if [[ $1 == phone_share ]] && ! $android; then test_seconds=1080 least=1200; fi
  # phone_talk keeps the phone locked for over two minutes, and on a busy
  # Mac the simulator's lock and unlock presses alone have taken 260 s and
  # 113 s (Phones 52287909698), so it gets 15 minutes and its file 16.
  if [[ $1 == phone_talk ]]; then test_seconds=900 least=960; fi
  if [[ -n ${PHONE_APP:-} ]]; then
    target=integration_test/phones.dart
    built=(--use-application-binary "$PHONE_APP")
  fi
  while :; do
    local dialog
    while $android; do
      if [[ $(timeout 15 adb -s "$device" get-state 2>/dev/null) != device ]]; then
        emulator_bad lost "$1" "it was offline before the file started"
      elif dialog=$(system_dialog); [[ -n $dialog ]]; then
        emulator_bad unhealthy "$1" "Android's \"$dialog\" dialog held the focus before the file started"
      else
        break
      fi
    done
    local args=(drive --no-pub -d "$device"
      --driver test_driver/integration_test.dart
      --target "$target" ${built[@]+"${built[@]}"}
      --dart-define=KAPYNOTES_SYNC=false
      --dart-define=KAPYNOTES_DEVICE_SHOTS="$device"
      --timeout="$test_seconds" --screenshot=build/screenshots)
    # A marker sent through the tee lands in $log after anything the last run
    # printed that the tee hasn't written yet, so once it's there, emptying
    # $log leaves none of the last run's lines to be read as this run's.
    local mark="== $1_test.dart run $(( tries + 1 ))" waited
    echo "$mark" >&3
    for (( waited = 0; waited < 50; waited++ )); do
      grep -qxF -- "$mark" "$log" && break
      sleep 0.1
    done
    : > "$log"
    if [[ -n ${PHONE_APP:-} ]]; then
      if $android; then
        adb -s "$device" shell setprop debug.kapynotes.phone_test "$1"
      else
        echo "$1" > "$PHONE_TEST_FILE"
      fi
    fi
    local stopped=false hang= connected=false size=0 now launched= why= served anr_at= anr_seen=0
    # phone_share's is never under its test's own time, whatever
    # PHONE_FILE_MINUTES says; every other file's is that.
    local file_limit=$(( limit > least ? limit : least ))
    note "$1_test.dart run $(( tries + 1 )) started"
    set -m
    flutter "${args[@]}" >&3 2>&1 &
    local pid=$! started=$SECONDS quiet=$SECONDS
    set +m
    if [[ -n ${PHONE_APP:-} ]]; then launched=$started; fi
    while kill -0 "$pid" 2>/dev/null; do
      if (( launch || stall )); then
        now=$(wc -c < "$log")
        if (( now != size )); then size=$now quiet=$SECONDS; fi
        if [[ -z $launched ]] && grep -qE 'Installing build/.*\.apk' "$log"; then
          launched=$SECONDS
          note "$1_test.dart built and installed"
        fi
        if ! $connected && grep -qE 'Connected to Flutter application|[0-9]{2}:[0-9]{2} \+[0-9]+' "$log"; then
          connected=true
          note "$1_test.dart connected"
        fi
      fi
      if ! $connected && [[ -n $launched ]] && (( launch && SECONDS - launched >= launch )); then
        echo "$1_test.dart's app hadn't connected $launch seconds after its launch, so it was stopped"
        hang=launch
        why=$(hang_said launch)
      elif $connected && (( stall && SECONDS - quiet >= stall )); then
        echo "$1_test.dart's app connected, then nothing new reached the log for $stall seconds, so it was stopped"
        hang=stall
        why=$(hang_said stall)
      elif (( SECONDS - started >= file_limit )); then
        echo "::error::$1_test.dart was still running after $(( file_limit / 60 )) minutes and was stopped"
        why="still running after $(( file_limit / 60 )) minutes"
      elif $android && { grep -q 'Exception attempting to connect to the VM Service' "$log" ||
        (( $(grep -c 'unusually long time to connect' "$log") >= 30 )); }; then
        echo "::warning::$1_test.dart could not reach the app's VM Service and was stopped"
        why="the app's VM Service could not be reached"
      elif $android && served=$(grep -c 'is not served' "$log") && (( served >= served_limit )); then
        echo "::warning::$1_test.dart was stopped: the emulator's keyboard ignored the app $served times, which a healthy emulator never does"
        why="the emulator's keyboard stopped serving the app"
      elif $android && ! anr_watch "$1"; then
        why="Kapy Notes was still not responding $anr_seconds seconds after Wait"
        echo "::error::$1_test.dart was stopped: $why"
      else
        sleep 5
        continue
      fi
      stop "$1" "$pid"
      stopped=true
      break
    done
    wait "$pid"
    code=$?
    if $stopped && (( code == 0 )); then code=1; fi
    limit=$(( ${PHONE_FILE_MINUTES:-20} * 60 ))
    local bad= what=
    if $android; then
      served=$(grep -c 'is not served' "$log")
      if (( served >= served_limit )); then
        bad=unhealthy
        what="its keyboard ignored the app $served times (\"Ignoring showSoftInput() … is not served\")"
      elif grep -q 'device offline' "$log"; then
        bad=lost
        what="it went offline mid-file (\"device offline\")"
      fi
    fi
    if (( code == 0 )); then
      note "$1_test.dart passed after $(( SECONDS - started )) s"
      if (( anr_seen )); then
        echo "::warning::$1_test.dart passed, but Kapy Notes wasn't responding $anr_seen time(s) during it"
        echo "- $1_test.dart passed, but Kapy Notes wasn't responding $anr_seen time(s) during it" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
      fi
      if [[ -n $bad ]]; then emulator_bad "$bad" "$1" "$what"; fi
      return 0
    fi
    sleep 1
    if [[ -z $hang ]] && grep -q 'Error waiting for a debug connection' "$log" &&
      ! grep -qE '[0-9]{2}:[0-9]{2} \+[0-9]+' "$log"; then
      hang=launch
    fi
    note "$1_test.dart failed after $(( SECONDS - started )) s${hang:+: $(hang_said "$hang")}$($stopped && echo ", stopped")"
    if [[ -n $hang ]]; then
      if (( tries == 0 )) && ! failed_test && { ! $android || (( SECONDS < retry_until )); }; then
        tries=1 first_hang=$hang
        echo "::warning::$1_test.dart hung: $(hang_said "$hang"). Running it again"
        echo "- $1_test.dart hung: $(hang_said "$hang"). It ran again" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
        if [[ -n $bad ]]; then emulator_bad "$bad" "$1" "$what"; fi
        continue
      fi
      if $stopped; then stopped_fail "$1" "$why"; fi
      if [[ -n $first_hang ]]; then
        echo "::error::FAIL $1_test.dart hung twice. First run: $(hang_said "$first_hang"). Second run: $(hang_said "$hang")"
      else
        echo "::error::FAIL $1_test.dart hung: $(hang_said "$hang")"
      fi
      status=1
      if [[ -n $bad ]]; then emulator_bad "$bad" "$1" "$what"; fi
      return
    fi
    local lost_app=false
    if $android && [[ -z $bad ]] && app_lost; then lost_app=true; fi
    if { [[ $bad == lost ]] || $lost_app; } && ! $stopped && ! failed_test && grep -q 'All tests passed!' "$log"; then
      echo "::warning::$1_test.dart passed, but the emulator dropped before its results came back, so its Flutter screenshots are missing"
      note "$1_test.dart passed after $(( SECONDS - started )) s, then the emulator dropped"
      if [[ -n $bad ]]; then emulator_bad "$bad" "$1" "$what"; else restart_adb; fi
      return 0
    fi
    if { [[ -z $bad ]] && ! $lost_app; } || (( tries > 0 || SECONDS >= retry_until )) || failed_test; then
      if $stopped; then
        echo "::error::FAIL $1_test.dart was stopped, so it never finished: $why"
        stopped_fail "$1" "$why"
      fi
      status=1
      if [[ -n $bad ]]; then emulator_bad "$bad" "$1" "$what"; fi
      return
    fi
    tries=1
    echo "::warning::the emulator spoiled $1_test.dart's run, not a test; running it again"
    echo "- $1_test.dart's run was spoiled by the emulator${why:+ ($why)}. It ran again" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
    if [[ -n $bad ]]; then emulator_bad "$bad" "$1" "$what"; else restart_adb; fi
  done
}

# The app's privacy entries on the simulator, from its TCC.db: with $1, only
# its entry for kTCCService$1 (such as Microphone), which reads 2 when it's
# allowed, 0 when it's refused and nothing when there's none. "unknown" when
# the database can't be read.
privacy_entry() {
  local db
  db=$(xcrun simctl list devices -j 2>/dev/null | python3 -c '
import json, sys
for devices in json.load(sys.stdin)["devices"].values():
    for d in devices:
        if d["udid"] == sys.argv[1]:
            print(d["dataPath"])
' "$device" 2>/dev/null)/Library/TCC/TCC.db
  if [[ ! -f $db ]]; then echo unknown; return; fi
  sqlite3 -cmd '.timeout 2000' "$db" \
    "SELECT auth_value FROM access WHERE client = 'com.kapybara.kapynotes'${1:+ AND service = 'kTCCService$1'}" \
    2>/dev/null || echo unknown
}

# Sets the simulator's $2 (microphone or reminders) for the app with simctl
# privacy $1 (grant or revoke), and waits until it holds. flutter drive
# uninstalls the app as a file ends, and on a busy runner the simulator takes
# the app's privacy entries away seconds later: a grant made in between went
# with them, and the next file's app found its microphone never granted
# (KAP-708) or was asked about Reminders (KAP-703). So the last file's
# entries are first given PHONE_PRIVACY_SECONDS (20) to go, then the new one
# is read back until it has read the same for 3 seconds, and made again
# whenever it's found undone. What it found goes to the log, anything amiss
# in a warning, and a setting that never holds fails the run.
set_privacy() {
  local action=$1 what=$2 service want now waited began held=0
  local most=${PHONE_PRIVACY_SECONDS:-20}
  case $what in
    microphone) service=Microphone ;;
    reminders) service=Reminders ;;
  esac
  want=2
  if [[ $action == revoke ]]; then want=0; fi
  for (( waited = 0; waited < most; waited++ )); do
    now=$(privacy_entry)
    [[ -z $now || $now == unknown ]] && break
    sleep 1
  done
  if (( waited == most )); then
    echo "::warning::the app's privacy entries from the last file were still there after $most seconds; setting its $what anyway"
  fi
  xcrun simctl privacy "$device" "$action" "$what" com.kapybara.kapynotes || return 1
  began=$SECONDS
  while (( SECONDS - began < most )); do
    sleep 1
    now=$(privacy_entry "$service")
    if [[ $now == unknown ]]; then
      echo "::warning::the simulator's TCC.db can't be read, so the $what $action isn't checked"
      return 0
    fi
    if [[ $now == "$want" ]]; then
      held=$(( held + 1 ))
      if (( held >= 3 )); then
        echo "The $what $action held. The last file's privacy entries took $waited seconds to go before it was made"
        note "$what $action held"
        return 0
      fi
      continue
    fi
    held=0
    echo "::warning::the simulator undid the app's $what $action $(( SECONDS - began )) seconds after it was made (its entry reads \"${now:-none}\"), so it was made again"
    note "$what $action undone, made again"
    xcrun simctl privacy "$device" "$action" "$what" com.kapybara.kapynotes || return 1
  done
  echo "::error::the simulator's $what $action didn't hold for 3 seconds in $most (its entry reads \"${now:-none}\")"
  note "$what $action didn't hold"
  return 1
}

navbar() {
  timeout 30 adb -s "$device" shell cmd overlay enable-exclusive --category \
    "com.android.internal.systemui.navbar.$1"
  sleep 3
}

if $android; then emulator_state; fi
for test in "${tests[@]}"; do
  for (( round = 1; round <= ${PHONE_REPEAT:-1}; round++ )); do drive "$test"; done
done

# Reminders, on an iPhone only: Android has none. An iPhone ends an app
# whose permissions change while it runs, and flutter drive uninstalls the
# app when a file ends, taking its permissions with it, so each file's are
# set before it starts: refused, for the screen that points to Settings, then
# allowed.
if ! $android; then
  if wanted phone_reminders_refused; then
    set_privacy revoke reminders || status=1
    drive phone_reminders_refused
  fi
  if wanted phone_reminders; then
    set_privacy grant reminders || status=1
    drive phone_reminders
  fi
fi

# The tests that use the microphone come last, phone_recording_away the
# very last (phone_talk, a made-up talk, locks the phone too): it
# records, locks the phone and opens Settings over the app, none of which the
# others expect. An iPhone ends an app whose permissions change while it runs,
# so a simulator's microphone is granted before each of them starts: flutter
# drive uninstalls the app when a file ends, and its permissions go with it.
# An emulator's is granted by the test's host.
for test in phone_talk phone_remove_noise phone_recording_away; do
  for (( round = 1; round <= ${PHONE_REPEAT:-1}; round++ )); do
    if wanted "$test" && ! $android && ! adb -s "$device" get-state >/dev/null 2>&1; then
      set_privacy grant microphone || status=1
    fi
    drive "$test"
  done
done

# phone_upright starts with the emulator held on its side, auto-rotate on,
# and stands it up and puts auto-rotate back as it was afterwards: the app
# has to stay upright on its own, and turn for a full-screen photo or video.
if { $android || adb -s "$device" get-state >/dev/null 2>&1; } && wanted phone_upright; then
  turn=$(timeout 30 adb -s "$device" shell wm user-rotation | tr -d '\r')
  timeout 30 adb -s "$device" shell wm user-rotation free
  timeout 30 adb -s "$device" emu sensor set acceleration 9.81:0:0
  sleep 3
  drive phone_upright
  timeout 30 adb -s "$device" emu sensor set acceleration 0:9.81:0
  # shellcheck disable=SC2086 # "free" or "lock 1", as two words.
  timeout 30 adb -s "$device" shell wm user-rotation ${turn:-free}
fi

if { $android || adb -s "$device" get-state >/dev/null 2>&1; } && wanted phone_bar_android; then
  mode=$(timeout 30 adb -s "$device" shell settings get secure navigation_mode | tr -d '\r')
  navbar threebutton
  drive phone_bar_android
  case "$mode" in
    1) navbar twobutton ;;
    2) navbar gestural ;;
  esac
fi
finish "$status"
