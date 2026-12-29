#!/bin/bash
# The Linux meeting recorder's check (KAP-1009): PipeWire with its PulseAudio
# server, as a desktop runs it, inside a container, never on a desktop of
# your own (it changes the default output and microphone).
#
#   docker run --rm -v <dir>:/work --tmpfs /small:size=260m <image> \
#     bash /work/run.sh
#
# /work holds this script, analyze.py and check, built on the host with
#   dart compile exe tool/ci/meeting_linux/check.dart -o <dir>/check
# FFMPEG_DIR=<dir> puts the ffmpeg in <dir> first on PATH. The image needs pipewire, pipewire-pulse, wireplumber, pulseaudio-utils,
# ffmpeg, dbus and python3-numpy.
#
# "The others" are a 440 Hz tone played to the speakers; "you" an 880 Hz
# tone played into a null sink whose monitor is the microphone. While the
# recording is off the record or asleep they switch to 1320 and 1760 Hz,
# so any of that in a track is sound that should never have been written.
# Both have a 60 ms gap every second, at the same moments, which show holes
# and drift between the tracks.
set -uo pipefail
cd /work
# The ffmpeg the packages ship (packaging/linux/build_ffmpeg.sh), when given:
# the recorder runs whichever is first on PATH, as the app does.
[[ -n ${FFMPEG_DIR:-} ]] && export PATH="$FFMPEG_DIR:$PATH"
echo "recording with $(command -v ffmpeg): $(ffmpeg -hide_banner -version | head -1)"
export XDG_RUNTIME_DIR=/tmp/xdg
mkdir -p $XDG_RUNTIME_DIR && chmod 700 $XDG_RUNTIME_DIR
eval "$(dbus-launch --sh-syntax)"
mkdir -p /run/dbus
dbus-daemon --session --address=unix:path=/tmp/system_bus --fork --print-pid >/dev/null
export DBUS_SYSTEM_BUS_ADDRESS=unix:path=/tmp/system_bus
pipewire >/tmp/pw.log 2>&1 &
sleep 1
wireplumber >/tmp/wp.log 2>&1 &
sleep 1
pipewire-pulse >/tmp/pwp.log 2>&1 &
sleep 2
pactl info | grep -E 'Server Name'

# Fresh devices for each mode: a remapped source keeps what it last had
# buffered and hands it to its next reader, which a real microphone doesn't.
fresh_devices() {
  for m in $(pactl list short modules | awk '/module-(null-sink|remap-source)/ { print $1 }' | sort -rn); do
    pactl unload-module "$m"
  done
  pactl load-module module-null-sink sink_name=speakers >/dev/null
  pactl load-module module-null-sink sink_name=speakers2 >/dev/null
  pactl load-module module-null-sink sink_name=room >/dev/null
  pactl load-module module-null-sink sink_name=room2 >/dev/null
  pactl load-module module-remap-source master=room.monitor source_name=mic >/dev/null
  pactl load-module module-remap-source master=room2.monitor source_name=mic2 >/dev/null
  pactl set-default-sink speakers
  pactl set-default-source mic
  sleep 0.5
}
fresh_devices
sleep 1
# The call app: a recorder under its own program name, as a real one has.
cp "$(command -v pacat)" /usr/local/bin/zoom

python3 - <<'PY'
import numpy as np
rate = 16000
def tone(main, off, seconds=125):
    t = np.arange(seconds * rate) / rate
    f = np.where((t >= 6) & (t < 10), off, main) if off else np.full_like(t, main)
    phase = 2 * np.pi * np.cumsum(f) / rate
    s = 0.3 * np.sin(phase)
    for k in range(seconds):
        a = int((k + 0.5) * rate)
        s[a:a + int(0.06 * rate)] = 0
    (s * 32767).astype('<i2').tofile(f'/work/{name}.raw')
for name, main, off in [('others', 440, 1320), ('you', 880, 1760),
                        ('others2', 660, None), ('you2', 990, None)]:
    tone(main, off)
PY

echo "=================== call"
fresh_devices
rm -rf /work/rec-call
zoom --record --raw --client-name='ZOOM VoiceEngine' /dev/null &
ZOOM_PID=$! /work/check call /work/rec-call
echo "mic holders after the call: $(pactl list source-outputs | grep -c 'application.process.binary')"

for mode in ${MODES:-long devices sleep}; do
  echo "=================== $mode"
  fresh_devices
  rm -rf /work/rec-$mode
  /work/check $mode /work/rec-$mode
  sleep 1
done

echo "=================== disk"
fresh_devices
rm -rf /small/*
/work/check disk /small/rec-disk
mkdir -p /work/rec-disk && cp -r /small/rec-disk/. /work/rec-disk/
rm -rf /small/*

echo "=================== kill"
fresh_devices
rm -rf /work/rec-kill
/work/check kill /work/rec-kill &
check=$!
for _ in $(seq 100); do [[ -f /work/rec-kill/ready ]] && break; sleep 0.1; done
kill -9 $check
echo "killed the recorder (pid $check) mid-recording"
sleep 1
echo "Kapy Notes streams left on the sound server: $(pactl list source-outputs | grep -c 'application.name = "Kapy Notes"')"
echo "ffmpeg processes left: $(pgrep -c -x ffmpeg)"
pkill -x paplay
/work/check recover /work/rec-kill

echo "=================== analysis"
python3 /work/analyze.py /work/rec-call /work/rec-long /work/rec-devices /work/rec-sleep /work/rec-disk /work/rec-kill
