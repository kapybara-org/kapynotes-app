#!/bin/bash
# Checks phone_screenshots.sh's hang handling on any Linux or macOS machine,
# with no device, no Flutter and no Xcode: fake flutter, xcrun and adb commands
# stand in for them. Each case drives one test file, whose fake flutter drive
# does one thing per run:
#   never      prints nothing, as an app that never connects
#   never-term the same, but says "Error waiting for a debug connection" when
#              it's stopped, as flutter drive does
#   giveup     prints nothing for 2 seconds, then gives up as flutter drive
#              does when the app never connects
#   build-hang starts a build that never ends
#   stall      connects, prints a test line, then nothing more
#   fail-stall the same, after a test that failed
#   drop-stall the same, after the emulator went offline
#   chatty     connects, then prints a line every second and never finishes
#   slow       takes a second to connect and goes quiet for one, then passes
#   pass       connects and passes
#   fail       connects and fails a test
#   vm-lost    says the app's VM Service refused it and waits for a stop, then
#              exits 0 as the flutter tool does when it's stopped
#   vm-late    the same, after printing that every test passed
#   flood      connects, says 12 times that the keyboard ignored it ("is not
#              served"), as an unhealthy emulator does, and waits for a stop
#   flood-fail the same, then fails a test
#   drop-pass  passes, then the emulator goes offline
#   drop-fail  fails a test, then the emulator goes offline
#   anr        connects, then hangs with Android's "Kapy Notes isn't
#              responding" dialog up until Wait is pressed, then passes 7
#              seconds later
#   anr-stuck  the same, but the app never comes back after Wait
#   anr-again  connects, then has the same dialog up with no new ANR
#              recorded, as Android shows an old one again, until a button on
#              it is pressed, then passes
#   anr-late   the same as anr, a minute later, by another process, whose
#              drop box entry comes 7 seconds after its dialog, as Android
#              writes it
# Each ANR the fake app has goes in the fake events log and drop box, whose
# /data/anr also holds a newer trace of another app's.
# On the fake emulator, where flutter drive builds the app, each run first
# prints a build and an install. The case checks the script's exit code, how
# many runs it made, how long it took, what it said and what it wrote to the
# progress file. The launch and stall limits are 3 seconds here. With SLOW_TEE
# set, a tee that passes each line on 3 seconds late stands in for the
# real one, and TESTS names the files to run instead of phone_about. With
# EMULATOR set, a fake emulator process runs from the fake SDK's emulator
# folder: "graceful" ends when adb tells it to, "stuck" never does. After the
# script, the case tells it to shut down again, as the step that started it
# does, and fails if it's still running, since that step would then hang.
# On the fake emulator, the fake SDK's emulator command stands in for a
# restart: it notes its arguments and runs until adb tells it to stop.
# BEFORE, when set, runs in the case's folder before the script, to leave
# the fake emulator offline, showing a dialog, never booting again, or with
# a fault that survives a restart (sticky).
#
#   bash tool/ci/phone_screenshots_test.sh
set -u
# Each case runs each file once, whatever the job's own PHONE_REPEAT is.
unset PHONE_REPEAT

script=$(cd "$(dirname "$0")" && pwd)/phone_screenshots.sh
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

mkdir "$root/bin"
cat > "$root/bin/flutter" <<'EOF'
#!/bin/bash
# Uninstalling the app as it ends takes its privacy entries away a second
# later, as a busy simulator does.
trap '(sleep 1; rm -f "$FAKE_DIR/tcc") > /dev/null 2>&1 &' EXIT
run=$(( $(cat "$FAKE_DIR/runs" 2>/dev/null || echo 0) + 1 ))
echo "$run" > "$FAKE_DIR/runs"
read -ra plan <<< "$FAKE_PLAN"
connect() { echo "VMServiceFlutterDriver: Connected to Flutter application."; }
mode=${plan[run - 1]:-pass}
if [[ $* != *--use-application-binary* ]]; then
  echo "Running Gradle task 'assembleDebug'..."
  if [[ $mode == build-hang ]]; then sleep 1000; fi
  sleep 1
  echo "Installing build/app/outputs/flutter-apk/app-debug.apk..."
fi
case $mode in
  never) sleep 1000 ;;
  never-term)
    trap 'echo "Error waiting for a debug connection: The log reader failed unexpectedly"; exit 1' TERM
    sleep 1000 &
    wait ;;
  giveup) sleep 2; echo "Error waiting for a debug connection: The log reader failed unexpectedly"; exit 1 ;;
  stall) connect; echo "flutter: 00:00 +0: a test"; sleep 1000 ;;
  fail-stall) connect; echo "flutter: 00:01 +0 -1: a test [E]"; sleep 1000 ;;
  drop-stall) connect; echo "flutter: 00:00 +0: a test"; echo "adb: device offline"; sleep 1000 ;;
  chatty) connect; while :; do echo "flutter: 00:00 +0: still going"; sleep 1; done ;;
  slow) sleep 1; connect; sleep 1; echo "flutter: 00:02 +1: All tests passed!" ;;
  pass) connect; echo "flutter: 00:01 +1: All tests passed!" ;;
  fail) connect; echo "flutter: 00:01 +0 -1: Some tests failed."; exit 1 ;;
  vm-lost | vm-late)
    trap 'exit 0' TERM
    if [[ $mode == vm-late ]]; then connect; echo "flutter: 00:01 +1: All tests passed!"; fi
    echo "Exception attempting to connect to the VM Service: SocketException: Connection refused"
    sleep 1000 &
    wait ;;
  flood | flood-fail)
    trap 'exit 0' TERM
    connect
    for _ in {1..12}; do
      echo "W/InputMethodManager( 4242): Ignoring showSoftInput() as view=io.flutter.embedding.android.FlutterView{1} is not served."
    done
    if [[ $mode == flood-fail ]]; then
      echo "flutter: 00:01 +0 -1: a test [E]"
      echo "flutter: 00:01 +0 -1: Some tests failed."
      exit 1
    fi
    sleep 1000 &
    wait ;;
  drop-pass)
    connect
    echo "flutter: 00:01 +1: All tests passed!"
    echo "Original error: ext.flutter.driver: (112) Service has disappeared"
    echo "adb: device offline"
    exit 1 ;;
  drop-fail)
    connect
    echo "flutter: 00:01 +0 -1: a test [E]"
    echo "adb: device offline"
    exit 1 ;;
  anr-again)
    connect
    echo "  mCurrentFocus=Window{4a1f u0 Application Not Responding: com.kapybara.kapynotes}" > "$FAKE_DIR/dialog"
    while [[ -f $FAKE_DIR/dialog ]]; do echo "flutter: 00:00 +0: a test"; sleep 1; done
    echo "flutter: 00:02 +1: All tests passed!" ;;
  anr | anr-stuck | anr-late)
    trap 'exit 0' TERM
    connect
    touch "$FAKE_DIR/hung"
    if [[ $mode == anr-late ]]; then
      echo "12-26 08:27:20.100   654   700 I am_anr  : [0,5151,com.kapybara.kapynotes,1,Input dispatching timed out]" >> "$FAKE_DIR/events"
      (sleep 7; echo 5151 >> "$FAKE_DIR/recorded") > /dev/null 2>&1 &
    else
      echo "12-26 08:26:20.100   654   700 I am_anr  : [0,4242,com.kapybara.kapynotes,1,Input dispatching timed out]" >> "$FAKE_DIR/events"
      echo 4242 >> "$FAKE_DIR/recorded"
    fi
    if [[ $mode == anr-stuck ]]; then touch "$FAKE_DIR/stuck"; fi
    echo "  mCurrentFocus=Window{4a1f u0 Application Not Responding: com.kapybara.kapynotes}" > "$FAKE_DIR/dialog"
    for (( waited = 0; waited < 60; waited++ )); do
      if [[ ! -f $FAKE_DIR/hung ]]; then
        for _ in {1..7}; do echo "flutter: 00:10 +0: a test"; sleep 1; done
        echo "flutter: 00:20 +1: All tests passed!"
        exit 0
      fi
      echo "flutter: 00:00 +0: a test"
      sleep 1
    done
    exit 1 ;;
esac
EOF
cat > "$root/bin/xcrun" <<'EOF'
#!/bin/bash
if [[ $* == *screenshot* ]]; then : > "${@: -1}"; fi
if [[ $* == 'simctl list devices -j' && ! -f $FAKE_DIR/notcc ]]; then
  mkdir -p "$FAKE_DIR/sim/Library/TCC"
  : > "$FAKE_DIR/sim/Library/TCC/TCC.db"
  echo '{"devices": {"iOS": [{"udid": "'"$FAKE_DEVICE"'", "dataPath": "'"$FAKE_DIR/sim"'"}]}}'
fi
if [[ "$1 $2" == 'simctl privacy' ]]; then
  # The app's entries are lines of the service and its value in tcc. The
  # last file's entries still there are noted as stale. undo-once has the
  # entry taken away 2 seconds after it's made, as the last file's late
  # uninstall would, once; undo-always every time.
  if [[ -s $FAKE_DIR/tcc ]]; then stale=" over stale entries"; fi
  echo "$4 $5${stale:-}" >> "$FAKE_DIR/privacy"
  value=2
  if [[ $4 == revoke ]]; then value=0; fi
  echo "$5 $value" > "$FAKE_DIR/tcc"
  if [[ -f $FAKE_DIR/undo-once || -f $FAKE_DIR/undo-always ]]; then
    rm -f "$FAKE_DIR/undo-once"
    (sleep 2; rm -f "$FAKE_DIR/tcc") > /dev/null 2>&1 &
  fi
fi
EOF
cat > "$root/bin/sqlite3" <<'EOF'
#!/bin/bash
service=$(grep -oE "kTCCService[A-Za-z]+" <<< "${@: -1}" | cut -c12- | tr '[:upper:]' '[:lower:]')
while read -r name value; do
  if [[ -z $service || $name == "$service" ]]; then echo "$value"; fi
done < <(cat "$FAKE_DIR/tcc" 2>/dev/null)
EOF
cat > "$root/bin/adb" <<'EOF'
#!/bin/bash
if [[ $FAKE_DEVICE != emulator-* ]]; then exit 1; fi
case $* in
  *setprop*) echo "fake adb: $*" ;;
  *get-state*)
    if [[ -f $FAKE_DIR/offline ]]; then echo "error: device offline" >&2; exit 1; fi
    echo device ;;
  *boot_completed*)
    if [[ -f $FAKE_DIR/noboot ]]; then exit 1; fi
    echo 1 ;;
  *dumpsys\ window*)
    if [[ -f $FAKE_DIR/dialog ]]; then cat "$FAKE_DIR/dialog"; fi ;;
  *dumpsys\ input*)
    responsive=true
    if [[ -f $FAKE_DIR/hung ]]; then responsive=false; fi
    # The live connections, then the dispatcher as it was at the last ANR.
    printf '%s\n' 'Input Dispatcher State:' '  Connections:' \
      "    692: channelName='b1c05a com.kapybara.kapynotes/com.kapybara.kapynotes.MainActivity', status=NORMAL, monitor=false, responsive=$responsive" \
      '  AppSwitch: not pending' 'Input Dispatcher State at time of last ANR:' '  Connections:' \
      "    692: channelName='b1c05a com.kapybara.kapynotes/com.kapybara.kapynotes.MainActivity', status=NORMAL, monitor=false, responsive=false" ;;
  *cat\ /sdcard/anr-dialog.xml*)
    echo '<node index="0" text="Close app" resource-id="android:id/aerr_close" class="android.widget.Button" package="android" bounds="[70,1170][1010,1296]" drawing-order="1" hint="" />'
    echo '<node index="1" text="Wait" resource-id="android:id/aerr_wait" class="android.widget.Button" package="android" bounds="[70,1296][1010,1422]" drawing-order="2" hint="" />' ;;
  *dumpsys\ dropbox*)
    echo 'Drop box contents: 1 entries'
    while read -r pid; do
      printf '%s\n' '========================================' '2026-12-26 08:26:23 data_app_anr (text, 2048 bytes)' \
        'Process: com.kapybara.kapynotes' "PID: $pid" 'Subject: Input dispatching timed out'
    done < <(cat "$FAKE_DIR/recorded" 2>/dev/null) ;;
  *pidof*) echo 5151 ;;
  *logcat\ -d\ -b\ events*) cat "$FAKE_DIR/events" 2>/dev/null ;;
  *input\ tap*)
    echo "fake adb: tap ${*: -2}"
    rm -f "$FAKE_DIR/dialog"
    if [[ ! -f $FAKE_DIR/stuck ]]; then rm -f "$FAKE_DIR/hung"; fi ;;
  *su\ 0\ tar*)
    anr=$(mktemp -d)
    mkdir "$anr/anr"
    printf '%s\n' 'Subject: Input dispatching timed out (MainActivity is not responding. Waited 5001ms for MotionEvent)' '' \
      '----- pid 4242 at 2026-12-26 08:26:20.123 -----' 'Cmd line: com.kapybara.kapynotes' '"main" prio=5 tid=1 Blocked' \
      '  at com.kapybara.kapynotes.Fake.hold(Fake.kt:1)' '  at com.kapybara.kapynotes.Fake.run(Fake.kt:2)' \
      '  at android.os.Looper.loop(Looper.java:338)' '' > "$anr/anr/anr_2026-12-26-08-26-20-123"
    printf '%s\n' 'Subject: executing service com.google.android.gms/.geotimezone.GeoTimeZoneService, waited 20127ms' '' \
      '----- pid 1830 at 2026-12-26 08:26:40.000 -----' 'Cmd line: com.google.android.gms' '"main" prio=5 tid=1 Blocked' \
      '  at android.content.res.AssetManager.open(AssetManager.java:1)' '' > "$anr/anr/anr_2026-12-26-08-26-40-000"
    touch -t 202612260826.20 "$anr/anr/anr_2026-12-26-08-26-20-123"
    touch -t 202612260826.40 "$anr/anr/anr_2026-12-26-08-26-40-000"
    tar -cf - -C "$anr" anr
    rm -rf "$anr" ;;
  *emu\ kill*)
    if [[ $FAKE_EMULATOR != stuck && -f $FAKE_DIR/emulator.pid ]]; then
      kill "$(cat "$FAKE_DIR/emulator.pid")" 2>/dev/null
    fi ;;
esac
EOF
mkdir "$root/sdk"
cat > "$root/sdk/emulator" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE_DIR/emulator-starts"
if [[ ! -f $FAKE_DIR/sticky ]]; then rm -f "$FAKE_DIR/offline" "$FAKE_DIR/dialog"; fi
echo $$ > "$FAKE_DIR/emulator.pid"
exec "$(dirname "$0")/sleep" 1000
EOF
chmod +x "$root/bin/"* "$root/sdk/emulator"
mkdir "$root/slow"
cat > "$root/slow/tee" <<'EOF'
#!/bin/bash
while IFS= read -r line; do
  sleep 3
  printf '%s\n' "$line"
  printf '%s\n' "$line" >> "${@: -1}"
done
EOF
chmod +x "$root/slow/tee"

# check <name> <device> <plan> <exit code> <runs> <most seconds> <text>...:
# runs phone_about_test.dart under plan, one entry per run, and checks the
# result. Each text must
# be in the script's output, in the progress file after progress:, or in the
# job summary after summary:; one that starts with ! must not be in the output,
# and one after noprogress: must not be in the progress file. privacy: names
# a line the fake simctl privacy noted, its action and service, and
# privacies:N how many times it was used. PRIVACY, when set, replaces
# PHONE_PRIVACY_SECONDS. LAUNCH, when set, replaces the
# launch limit. restarts:N says how many fresh emulators the script booted,
# and starts: a text that must be in the arguments of one. saved: names a
# file the run must have left in build/screenshots. RESTARTS and BOOT,
# when set, replace the emulator's restart cap and boot limit.
check() {
  local name=$1 device=$2 plan=$3 want=$4 runs=$5 most=$6
  shift 6
  local dir=$root/$name app= path=$root/bin:$PATH
  mkdir "$dir"
  if [[ -n ${SLOW_TEE:-} ]]; then path=$root/slow:$path; fi
  if [[ $device != emulator-* ]]; then app=build/ios/Runner.app; fi
  app=${APP:-$app}
  local emulator=
  mkdir -p "$dir/sdk/emulator"
  cp "$(command -v sleep)" "$dir/sdk/emulator/sleep"
  cp "$root/sdk/emulator" "$dir/sdk/emulator/emulator"
  if [[ -n ${BEFORE:-} ]]; then (cd "$dir" && eval "$BEFORE"); fi
  if [[ -n ${EMULATOR:-} ]]; then
    "$dir/sdk/emulator/sleep" 1000 > /dev/null 2>&1 &
    emulator=$!
    echo "$emulator" > "$dir/emulator.pid"
  fi
  local began=$SECONDS
  (
    cd "$dir" &&
      PATH=$path FAKE_DIR=$dir FAKE_PLAN=$plan FAKE_DEVICE=$device FAKE_EMULATOR=${EMULATOR:-} \
        ANDROID_HOME=$dir/sdk ANDROID_SDK_ROOT= PHONE_SHUTDOWN_SECONDS=2 \
        PHONE_TESTS=${TESTS:-phone_about} PHONE_APP=$app PHONE_TEST_FILE=$dir/test-file \
        PHONE_LAUNCH_SECONDS=${LAUNCH:-3} PHONE_STALL_SECONDS=3 PHONE_ANR_SECONDS=4 PHONE_RETRY_MINUTES=${RETRY:-5} \
        PHONE_FIRST_FILE_MINUTES=1 GITHUB_STEP_SUMMARY=$dir/summary \
        PHONE_EMULATOR_RESTARTS=${RESTARTS:-2} PHONE_BOOT_SECONDS=${BOOT:-300} \
        PHONE_EMULATOR_OPTIONS='-no-window -no-snapshot' PHONE_PRIVACY_SECONDS=${PRIVACY:-20} \
        bash "$script" "$device" > "$dir/out" 2>&1
  )
  local code=$? took=$(( SECONDS - began )) problems=()
  if (( code != want )); then problems+=("exited $code, not $want"); fi
  local ran
  ran=$(cat "$dir/runs" 2>/dev/null || echo 0)
  if [[ $ran != "$runs" ]]; then problems+=("ran $ran times, not $runs"); fi
  if (( took > most )); then problems+=("took $took seconds, more than $most"); fi
  if [[ -n $emulator ]]; then
    PATH=$path FAKE_DIR=$dir FAKE_DEVICE=$device FAKE_EMULATOR=$EMULATOR adb -s "$device" emu kill
    sleep 1
    if kill -0 "$emulator" 2>/dev/null; then
      problems+=("the emulator was still running after the script, so the step would hang")
      kill -KILL "$emulator"
    fi
  fi
  if [[ -f $dir/emulator-starts ]] && kill -0 "$(cat "$dir/emulator.pid")" 2>/dev/null; then
    problems+=("a fresh emulator was still running after the script, so the step would hang")
    kill -KILL "$(cat "$dir/emulator.pid")"
  fi
  local text
  for text in "$@"; do
    if [[ $text == restarts:* ]]; then
      local booted
      booted=$(wc -l 2>/dev/null < "$dir/emulator-starts" || echo 0)
      if (( booted != ${text#restarts:} )); then
        problems+=("booted $booted fresh emulators, not ${text#restarts:}")
      fi
    elif [[ $text == starts:* ]]; then
      if ! grep -qF -- "${text#starts:}" "$dir/emulator-starts" 2>/dev/null; then
        problems+=("booted no fresh emulator with \"${text#starts:}\"")
      fi
    elif [[ $text == saved:* ]]; then
      if [[ ! -s $dir/build/screenshots/${text#saved:} ]]; then
        problems+=("left no build/screenshots/${text#saved:}")
      fi
    elif [[ $text == progress:* ]]; then
      if ! grep -qF -- "${text#progress:}" "$dir/build/screenshots/phone-progress.txt"; then
        problems+=("didn't write \"${text#progress:}\" to the progress file")
      fi
    elif [[ $text == noprogress:* ]]; then
      if grep -qF -- "${text#noprogress:}" "$dir/build/screenshots/phone-progress.txt"; then
        problems+=("wrote \"${text#noprogress:}\" to the progress file")
      fi
    elif [[ $text == privacy:* ]]; then
      if ! grep -qxF -- "${text#privacy:}" "$dir/privacy" 2>/dev/null; then
        problems+=("didn't set \"${text#privacy:}\" (set: $(paste -sd, "$dir/privacy" 2>/dev/null))")
      fi
    elif [[ $text == privacies:* ]]; then
      if [[ $(wc -l < "$dir/privacy" 2>/dev/null || echo 0) != "${text#privacies:}" ]]; then
        problems+=("set privacy $(wc -l < "$dir/privacy" 2>/dev/null || echo 0) times, not ${text#privacies:}")
      fi
    elif [[ $text == summary:* ]]; then
      if ! grep -qF -- "${text#summary:}" "$dir/summary" 2>/dev/null; then
        problems+=("didn't write \"${text#summary:}\" to the summary")
      fi
    elif [[ $text == '!'* ]]; then
      if grep -qF -- "${text#!}" "$dir/out"; then problems+=("said \"${text#!}\""); fi
    elif ! grep -qF -- "$text" "$dir/out"; then
      problems+=("didn't say \"$text\"")
    fi
  done
  if (( ${#problems[@]} )); then
    echo "FAIL $name: $(IFS=';'; echo "${problems[*]}")"
    sed 's/^/    /' "$dir/out"
  else
    echo "ok   $name (${took}s)"
  fi
}

ios=FAKE-UDID
{
  # Rule 1: an app that never connects is stopped within the launch limit
  # and runs once more.
  check launch-hang-then-pass $ios 'never pass' 0 2 20 \
    "hadn't connected 3 seconds after" \
    '::warning::phone_about_test.dart hung: the app never connected. Running it again' '!FAIL' \
    'progress:phone_about_test.dart run 1 started' \
    'progress:phone_about_test.dart failed after' 'progress:the app never connected, stopped' \
    'progress:phone_about_test.dart run 2 started' \
    'progress:phone_about_test.dart passed after' 'progress:done, exit 0' &
  # Rule 2: an app that connects and then goes quiet is stopped after the
  # stall limit and runs once more.
  check stall-then-pass $ios 'stall pass' 0 2 25 \
    'nothing new reached the log for 3 seconds' \
    '::warning::phone_about_test.dart hung: the app connected, then stalled' '!FAIL' \
    'progress:phone_about_test.dart connected' 'progress:the app connected, then stalled' &
  # Rule 3: a second hang fails the run with a FAIL line naming the file and
  # each run's kind of hang.
  check launch-hang-twice $ios 'never never' 1 2 35 \
    '::error::FAIL phone_about_test.dart hung twice. First run: the app never connected. Second run: the app never connected' &
  check stall-twice $ios 'stall stall' 1 2 45 \
    '::error::FAIL phone_about_test.dart hung twice. First run: the app connected, then stalled with nothing new in the log for 3 seconds. Second run: the app connected, then stalled' &
  check launch-hang-then-stall $ios 'never stall' 1 2 40 \
    '::error::FAIL phone_about_test.dart hung twice. First run: the app never connected. Second run: the app connected, then stalled' &
  # A test that fails is never run again, and a slow launch or a quiet stretch
  # within the limits is left alone.
  check test-fails $ios 'fail' 1 1 10 '!hung' '!Running it again' &
  # A test that fails before the app stalls is never run again either.
  check fail-then-stall $ios 'fail-stall pass' 1 1 30 '!Running it again' &
  check android-fail-then-stall emulator-5554 'fail-stall pass' 1 1 30 '!Running it again' &
  check slow-but-healthy $ios 'slow' 0 1 10 '!stopped' '!hung' &
  check pass $ios 'pass' 0 1 10 '!stopped' &
  # A file that keeps printing still stops at its wall-clock limit, and fails
  # without a second run, as before.
  check wall-clock-limit $ios 'chatty' 1 1 80 \
    '::error::phone_about_test.dart was still running after 1 minutes and was stopped' '!Running it again' &
  # When flutter drive itself gives up on an app that never connects, the
  # file runs once more, as before.
  check gives-up-then-pass $ios 'giveup pass' 0 2 20 \
    '::warning::phone_about_test.dart hung: the app never connected. Running it again' &
  # On an emulator, the launch is counted from the app's install, so a build
  # never counts towards it, and a build that hangs is stopped only at the
  # file's limit.
  check android-launch-hang-then-pass emulator-5554 'never pass' 0 2 25 \
    "hadn't connected 3 seconds after its launch" \
    '::warning::phone_about_test.dart hung: the app never connected. Running it again' \
    'progress:phone_about_test.dart built and installed' &
  check android-stall-then-pass emulator-5554 'stall pass' 0 2 30 \
    '::warning::phone_about_test.dart hung: the app connected, then stalled' &
  check android-build-hang-waits-for-limit emulator-5554 'build-hang' 1 1 80 \
    '::error::phone_about_test.dart was still running after 1 minutes and was stopped' '!hung' \
    'progress:phone_about_test.dart failed after' '!built and installed' &
  check android-gives-up-then-pass emulator-5554 'giveup pass' 0 2 25 \
    '::warning::phone_about_test.dart hung: the app never connected. Running it again' &
  # With an app built once, an emulator is told each file's test through a
  # system property, set again before the file's second run, and nothing is
  # built per file.
  APP=build/app/outputs/flutter-apk/app-debug.apk check android-prebuilt-app-picks-its-test \
    emulator-5554 'never pass' 0 2 25 \
    'fake adb: -s emulator-5554 shell setprop debug.kapynotes.phone_test phone_about' \
    '!Running Gradle' '!built and installed' &
  # What flutter drive says as it's stopped reaches the log on Linux too, so a
  # file stopped at its limit before connecting runs once more.
  # A file's lines that the tee is still passing on when the next file starts
  # never reach that file's log, so the next file's launch is still watched.
  SLOW_TEE=1 TESTS='phone_v2 phone_about' check late-lines-stay-with-their-file $ios 'pass never pass' 0 3 45 \
    '::warning::phone_about_test.dart hung: the app never connected. Running it again' &
  # Once the tests are over, an emulator that won't shut down is killed, and
  # the run still ends with the tests' result. The script finds the emulator
  # through /proc, so these run on Linux only.
  if [[ -e /proc/self/exe ]]; then
    EMULATOR=graceful check android-emulator-shuts-down emulator-5554 'pass' 0 1 20 \
      '!was killed' 'progress:done, exit 0' &
    EMULATOR=stuck check android-stuck-emulator-is-killed emulator-5554 'pass' 0 1 20 \
      '::warning::the emulator was still running 2 seconds after the tests, so it was killed' \
      "progress:the emulator didn't shut down, so it was killed" 'progress:done, exit 0' &
    EMULATOR=stuck check android-stuck-emulator-keeps-the-tests-result emulator-5554 'fail' 1 1 20 \
      'so it was killed' 'progress:done, exit 1' &
    # KAP-908: an emulator whose keyboard ignores the app is unhealthy. The
    # file is stopped at once, a fresh emulator booted, wiped, with the
    # step's options, and the file runs again on it.
    check android-unhealthy-keyboard-then-pass emulator-5554 'flood pass' 0 2 30 \
      "::warning::phone_about_test.dart was stopped: the emulator's keyboard ignored the app 12 times" \
      '::warning::Unhealthy emulator at phone_about_test.dart: its keyboard ignored the app 12 times' \
      'Booting a fresh emulator (restart 1 of 2)' '!FAIL' '!::error::' \
      'restarts:1' 'starts:-port 5554 -avd test -no-window -no-snapshot -wipe-data' \
      'progress:emulator restart 1' 'progress:a fresh emulator booted' \
      'progress:phone_about_test.dart passed after' 'progress:done, exit 0' \
      'summary:- Unhealthy emulator at phone_about_test.dart' &
    # A file stopped on a fresh emulator too fails, and the run ends there.
    check android-unhealthy-keyboard-twice-ends-the-run emulator-5554 'flood flood' 1 2 40 \
      '::error::FAIL phone_about_test.dart was stopped, so it never finished' \
      '::error::Unhealthy emulator: its keyboard ignored the app 12 times' \
      'at phone_about_test.dart, after the run had already failed. The run ends here' \
      'restarts:1' 'progress:done, exit 1' 'noprogress:passed after' &
    # An emulator that goes bad after its last restart ends the run.
    RESTARTS=1 TESTS='phone_v2 phone_about' check android-restarts-are-capped emulator-5554 'flood pass flood' 1 3 45 \
      '::error::Unhealthy emulator: its keyboard ignored the app 12 times' \
      'at phone_about_test.dart, after 1 restart. The run ends here' 'restarts:1' 'progress:done, exit 1' &
    # A test that fails is never run again, even on an emulator gone bad: the
    # run fails there, and ends, since the rest can't be trusted.
    TESTS='phone_v2 phone_about' check android-failed-test-on-unhealthy-emulator-ends-the-run emulator-5554 'flood-fail pass' 1 1 20 \
      '::error::Unhealthy emulator: its keyboard ignored the app 12 times' \
      'at phone_v2_test.dart, after the run had already failed' \
      'restarts:0' '!running it again' 'noprogress:passed after' &
    TESTS='phone_v2 phone_about' check android-failed-test-on-lost-emulator-ends-the-run emulator-5554 'drop-fail pass' 1 1 20 \
      '::error::Lost emulator: it went offline mid-file ("device offline") at phone_v2_test.dart, after the run had already failed' \
      'restarts:0' 'noprogress:passed after' &
    # A file that stalls on an emulator gone offline runs again on a fresh
    # one, and one that stalls again on it ends the run.
    check android-stall-on-lost-emulator-then-pass emulator-5554 'drop-stall pass' 0 2 30 \
      '::warning::Lost emulator at phone_about_test.dart: it went offline mid-file' 'restarts:1' &
    TESTS='phone_v2 phone_about' check android-stalls-twice-on-lost-emulator-ends-the-run emulator-5554 'drop-stall drop-stall pass' 1 2 45 \
      '::error::Lost emulator: it went offline mid-file ("device offline") at phone_v2_test.dart, after the run had already failed' \
      'restarts:1' &
    # A test that fails on a healthy emulator fails the run as before, with
    # no restart.
    check android-test-fails emulator-5554 'fail' 1 1 15 \
      '!Unhealthy emulator' '!Lost emulator' '!running it again' 'restarts:0' &
    check android-pass emulator-5554 'pass' 0 1 15 '!Unhealthy emulator' '!Lost emulator' 'restarts:0' &
    # A file that passed before the emulator went offline counts as passed,
    # and a fresh emulator replaces the lost one.
    check android-passed-then-lost emulator-5554 'drop-pass' 0 1 20 \
      '::warning::phone_about_test.dart passed, but the emulator dropped before its results came back' \
      '::warning::Lost emulator at phone_about_test.dart: it went offline mid-file ("device offline")' \
      'restarts:1' 'progress:phone_about_test.dart passed after' 'progress:done, exit 0' &
    # Before each file: an offline emulator, or a dialog of Android's holding
    # the focus, gets a fresh emulator before the file starts.
    BEFORE='touch offline' check android-offline-before-a-file emulator-5554 'pass' 0 1 20 \
      '::warning::Lost emulator at phone_about_test.dart: it was offline before the file started' 'restarts:1' &
    BEFORE='echo "  mCurrentFocus=Window{4a1f u0 Application Not Responding: com.android.systemui}" > dialog' \
      check android-system-dialog-before-a-file emulator-5554 'pass' 0 1 20 \
      "::warning::Unhealthy emulator at phone_about_test.dart: Android's \"Application Not Responding: com.android.systemui\" dialog held the focus" \
      'restarts:1' 'progress:done, exit 0' &
    # The app's own dialog during a file: what it left behind is saved and
    # said, Wait is pressed, and a pass with it is still flagged. An app that
    # doesn't come back after Wait has its file stopped as failed.
    check android-app-not-responding-comes-back emulator-5554 'anr' 0 1 30 \
      "::warning::Kapy Notes isn't responding at phone_about_test.dart, 08:26:20 UTC: Input dispatching timed out. Its main thread: Blocked, in com.kapybara.kapynotes.Fake.hold(Fake.kt:1) < com.kapybara.kapynotes.Fake.run(Fake.kt:2). Saved in anr-phone_about-1; pressing Wait" \
      'fake adb: tap 540 1359' 'Kapy Notes came back' \
      "::warning::phone_about_test.dart passed, but Kapy Notes wasn't responding 1 time(s) during it" \
      '!FAIL' '!::error::' 'saved:anr-phone_about-1/anr/anr_2026-12-26-08-26-20-123' \
      "summary:- Kapy Notes wasn't responding at phone_about_test.dart (08:26:20 UTC): Input dispatching timed out" \
      "summary:- phone_about_test.dart passed, but Kapy Notes wasn't responding" \
      'progress:Wait pressed' 'progress:came back after Wait' 'progress:done, exit 0' 'restarts:0' &
    check android-app-not-responding-never-comes-back emulator-5554 'anr-stuck' 1 1 35 \
      "::warning::Kapy Notes isn't responding at phone_about_test.dart" 'fake adb: tap 540 1359' \
      '::error::phone_about_test.dart was stopped: Kapy Notes was still not responding 4 seconds after Wait' \
      '::error::FAIL phone_about_test.dart was stopped, so it never finished' '!came back' '!Running it again' \
      "summary:- Kapy Notes wasn't responding at phone_about_test.dart" 'noprogress:passed after' \
      'progress:done, exit 1' 'restarts:0' &
    # Android showing the app's dialog again after Wait, with no new ANR
    # recorded, isn't counted; once the process it was for has gone, Close app
    # ends it.
    TESTS='phone_home kapy_ai_sheet' check android-old-dialog-shown-again emulator-5554 'anr anr-again' 0 2 40 \
      "::warning::Kapy Notes isn't responding at phone_home_test.dart, 08:26:20 UTC: Input dispatching timed out." \
      "::warning::Android showed Kapy Notes' \"isn't responding\" dialog again at kapy_ai_sheet_test.dart for the ANR at 08:26:20" \
      'fake adb: tap 540 1233' '!GeoTimeZoneService' "!Kapy Notes isn't responding at kapy_ai_sheet_test.dart" \
      "!kapy_ai_sheet_test.dart passed, but" 'progress:its app gone, Close app pressed' \
      "summary:- Android showed Kapy Notes' \"isn't responding\" dialog again for the ANR at 08:26:20" \
      'progress:done, exit 0' 'restarts:0' &
    # A new ANR whose drop box entry comes after its dialog is still new.
    TESTS='phone_home kapy_ai_sheet' check android-new-anr-late-in-the-drop-box emulator-5554 'anr anr-late' 0 2 45 \
      "::warning::Kapy Notes isn't responding at phone_home_test.dart" \
      "::warning::Kapy Notes isn't responding at kapy_ai_sheet_test.dart" \
      "::warning::kapy_ai_sheet_test.dart passed, but Kapy Notes wasn't responding 1 time(s) during it" \
      '!dialog again' 'saved:anr-kapy_ai_sheet-2/anr/anr_2026-12-26-08-26-20-123' 'progress:done, exit 0' &
    # The app's own dialog before a file is the app hanging, which its tests report.
    BEFORE='echo "  mCurrentFocus=Window{4a1f u0 Application Not Responding: com.kapybara.kapynotes}" > dialog' \
      check android-apps-own-dialog-is-left-to-its-tests emulator-5554 'pass' 0 1 20 '!Unhealthy emulator' 'restarts:0' &
    # A fault that every fresh emulator has ends the run after the last
    # restart, before any file runs.
    BEFORE='echo "  mCurrentFocus=Window{4a1f u0 Application Not Responding: com.android.systemui}" > dialog; touch sticky' \
      check android-unhealthy-after-every-restart emulator-5554 'pass' 1 0 30 \
      "::error::Unhealthy emulator: Android's \"Application Not Responding: com.android.systemui\" dialog held the focus before the file started at phone_about_test.dart, after 2 restarts" \
      'restarts:2' 'progress:done, exit 1' &
    BEFORE='touch noboot' BOOT=3 check android-fresh-emulator-never-boots emulator-5554 'flood' 1 1 30 \
      "::error::Lost emulator: a fresh emulator hadn't booted 3 seconds after restart 1" 'restarts:1' 'progress:done, exit 1' &
  fi
  LAUNCH=0 check android-stopped-before-connecting-then-pass emulator-5554 'never-term pass' 0 2 80 \
    '::error::phone_about_test.dart was still running after 1 minutes and was stopped' \
    '::warning::phone_about_test.dart hung: the app never connected. Running it again' &
  # A file stopped because its app's VM Service can't be reached never counts
  # as passed, though flutter drive exits 0 as it's stopped (KAP-896): it runs
  # once more, as an emulator-spoiled file does, and fails the run when that
  # run is stopped too, naming the file in the output, the summary and the
  # progress file.
  check android-vm-lost-then-pass emulator-5554 'vm-lost pass' 0 2 40 \
    "::warning::phone_about_test.dart could not reach the app's VM Service and was stopped" \
    '::warning::the emulator spoiled phone_about_test.dart' '!FAIL' \
    'progress:phone_about_test.dart failed after' 'progress:, stopped' \
    'progress:phone_about_test.dart run 2 started' 'progress:phone_about_test.dart passed after' \
    'summary:phone_about_test.dart' '!stopped files' 'restarts:0' &
  check android-vm-lost-twice emulator-5554 'vm-lost vm-lost' 1 2 60 \
    '::error::FAIL phone_about_test.dart was stopped, so it never finished' \
    '::error::the run failed with files the script had to stop: phone_about_test.dart' \
    "progress:the app's VM Service could not be reached" \
    'progress:stopped files: phone_about_test.dart' \
    'summary:- phone_about_test.dart (the app'"'"'s VM Service could not be reached)' \
    'progress:done, exit 1' 'noprogress:passed after' &
  check android-vm-lost-after-passing-is-no-pass emulator-5554 'vm-late vm-late' 1 2 60 \
    '::error::FAIL phone_about_test.dart was stopped, so it never finished' \
    'noprogress:passed after' &
  RETRY=0 check android-vm-lost-without-retry-time emulator-5554 'vm-lost pass' 1 1 40 \
    '::error::FAIL phone_about_test.dart was stopped, so it never finished' \
    'noprogress:passed after' &
  check wall-clock-limit-names-the-stopped-file $ios 'chatty' 1 1 80 \
    'summary:- phone_about_test.dart (still running after 1 minutes)' \
    'progress:stopped files: phone_about_test.dart (still running after 1 minutes)' &
  # A simulator's permission is set before the file that needs it, once the
  # last file's privacy entries have gone, and read back until it holds; one
  # the simulator undoes is made again (KAP-708, KAP-703).
  TESTS=phone_remove_noise check microphone-grant-holds $ios 'pass' 0 1 20 \
    'The microphone grant held' 'privacy:grant microphone' 'privacies:1' \
    'progress:microphone grant held' '!::warning::' &
  TESTS=phone_remove_noise BEFORE='echo "reminders 2" > tcc; (sleep 2; rm -f tcc) > /dev/null 2>&1 &' \
    check microphone-grant-waits-for-the-last-files-entries $ios 'pass' 0 1 25 \
    'The microphone grant held' 'privacy:grant microphone' 'privacies:1' '!::warning::' &
  TESTS=phone_remove_noise BEFORE='touch undo-once' check microphone-grant-undone-is-made-again $ios 'pass' 0 1 25 \
    '::warning::the simulator undid the app'"'"'s microphone grant' 'The microphone grant held' \
    'privacies:2' 'progress:microphone grant undone, made again' &
  TESTS=phone_remove_noise BEFORE='touch undo-always' PRIVACY=6 check microphone-grant-never-holds $ios 'pass' 1 1 20 \
    "::error::the simulator's microphone grant didn't hold for 3 seconds in 6" \
    'progress:microphone grant didn'"'"'t hold' &
  TESTS=phone_remove_noise BEFORE='touch notcc' check microphone-grant-unreadable $ios 'pass' 0 1 15 \
    "::warning::the simulator's TCC.db can't be read, so the microphone grant isn't checked" 'privacies:1' &
  TESTS='phone_reminders_refused phone_reminders' check reminders-refused-then-granted $ios 'pass pass' 0 2 30 \
    'The reminders revoke held' 'The reminders grant held' \
    'privacy:revoke reminders' 'privacy:grant reminders' 'privacies:2' '!::warning::' &
  TESTS=phone_about check privacy-left-alone-for-other-files $ios 'pass' 0 1 15 'privacies:0' &
  wait
} > "$root/results"
cat "$root/results"
if grep -q '^FAIL' "$root/results"; then
  echo "phone_screenshots.sh's hang handling fails some cases"
  exit 1
fi
echo "phone_screenshots.sh's hang handling passes every case"
