#!/usr/bin/env bash
# check's conditions are eval'd strings, expanded when they run.
# shellcheck disable=SC2016
#
# Meeting notes in the installed snap: a stand-in call, the control's
# question answered with Record, a recording made and kept, all strictly
# confined, once without the sleep interfaces and once with them, and
# nothing recorded while audio-record is disconnected.
#
#   packaging/linux/snap/meeting_check.sh <out-dir>
#
# snap.yml runs it on GitHub's Ubuntu 24.04 runner after check.sh, which
# leaves the snap installed with kapynotes-data connected. It needs
# PipeWire with its PulseAudio server and WirePlumber, pulseaudio-utils,
# Xvfb, xdotool, ImageMagick, tesseract and python3-gi, and starts its own
# sound server, display and stand-in tray. On a desktop of your own it would
# change the default output and microphone: don't.
#
# The call is tool/ci/meeting_linux's: pacat under the name zoom holding the
# microphone, and a tone playing. On X11 the control is the app's own window
# at the top of the screen; its buttons are found by their words (tesseract)
# and clicked. Each round must:
#   - run pactl inside the snap (staged, on the gnome platform's libraries);
#   - ask about the call, and record nothing until Record;
#   - record once Record is clicked: the snap's ffmpeg holds the microphone;
#   - hold sleep off while recording with shutdown and login-session-observe
#     connected, and record all the same without them, with no hold;
#   - stop on Stop and keep the recording in the meeting's folder.
# With audio-record disconnected, Record records nothing and the control says
# where the microphone is turned on.
# It also needs the tray item registered, with the platform's tray library.

set -euo pipefail

OUT="${1:?Usage: $0 <out-dir>}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
APP_ID="com.kapybara.kapynotes"
notes="$HOME/.local/share/$APP_ID"
uid="$(id -u)"
export XDG_RUNTIME_DIR="/run/user/$uid"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
[[ -S "$XDG_RUNTIME_DIR/bus" ]] || { echo "FAIL: no user session bus; run check.sh first" >&2; exit 1; }

started=()
cleanup() { if ((${#started[@]})); then kill "${started[@]}" 2>/dev/null || true; fi; }
trap cleanup EXIT
failed=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; failed=$((failed + 1)); fi; }
say() { printf '\n== %s\n' "$*"; }

say "sound, display and tray"
pipewire >"$OUT/pipewire.log" 2>&1 & started+=("$!"); sleep 1
wireplumber >"$OUT/wireplumber.log" 2>&1 & started+=("$!"); sleep 1
pipewire-pulse >"$OUT/pipewire-pulse.log" 2>&1 & started+=("$!"); sleep 2
pactl info | grep -E 'Server Name'
pactl load-module module-null-sink sink_name=speakers >/dev/null
pactl load-module module-null-sink sink_name=room >/dev/null
pactl load-module module-remap-source master=room.monitor source_name=mic >/dev/null
pactl set-default-sink speakers
pactl set-default-source mic
Xvfb :96 -screen 0 1440x900x24 -nolisten tcp >"$OUT/xvfb.log" 2>&1 & started+=("$!")
export DISPLAY=:96
python3 - "$OUT/tray.log" <<'PY' &
import sys
from gi.repository import Gio, GLib
log = open(sys.argv[1], "a", buffering=1)
xml = """<node><interface name='org.kde.StatusNotifierWatcher'>
<method name='RegisterStatusNotifierItem'><arg type='s' direction='in'/></method>
<method name='RegisterStatusNotifierHost'><arg type='s' direction='in'/></method>
<property name='RegisteredStatusNotifierItems' type='as' access='read'/>
<property name='IsStatusNotifierHostRegistered' type='b' access='read'/>
<property name='ProtocolVersion' type='i' access='read'/>
</interface></node>"""
iface = Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0]
items = []
def call(conn, sender, path, name, method, params, invocation):
    if method == "RegisterStatusNotifierItem":
        items.append(params.unpack()[0])
        log.write(f"item {sender} {params.unpack()[0]}\n")
    invocation.return_value(None)
def prop(conn, sender, path, name, key):
    return {"RegisteredStatusNotifierItems": GLib.Variant("as", items),
            "IsStatusNotifierHostRegistered": GLib.Variant("b", True),
            "ProtocolVersion": GLib.Variant("i", 0)}[key]
Gio.bus_own_name(Gio.BusType.SESSION, "org.kde.StatusNotifierWatcher", 0,
                 lambda c, n: c.register_object("/StatusNotifierWatcher", iface, call, prop, None),
                 None, None)
GLib.MainLoop().run()
PY
started+=("$!")
sleep 2

# The call app: a recorder under its own program name, as a real one has.
mkdir -p "$OUT/bin"
cp "$(command -v pacat)" "$OUT/bin/zoom"
python3 - "$OUT/tone.wav" <<'PY'
import math, struct, sys, wave
w = wave.open(sys.argv[1], "wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000)
w.writeframes(b"".join(struct.pack("<h", int(0.3 * 32767 * math.sin(2 * math.pi * 440 * i / 16000))) for i in range(16000 * 60)))
PY

say "pactl inside the snap"
check "pactl runs confined and reaches the sound server" \
  'snap run --shell kapy-notes -c "pactl info" >"$OUT/pactl-in-snap.log" 2>&1 && grep -q "Server Name" "$OUT/pactl-in-snap.log"'

# Past the first-run pages, as an everyday install is.
python3 - "$notes/kapy-notes.json" <<'PY'
import json, sys
path = sys.argv[1]
data = json.load(open(path))
data.update({"onboarding.v1": 1, "setup.v1": True})
json.dump(data, open(path, "w"))
PY
sudo snap connect kapy-notes:audio-record

recording() { pgrep -u "$uid" -x ffmpeg >/dev/null || grep -q 'application.name = "Kapy Notes"' <<<"$(pactl list source-outputs)"; }
written() { [[ -n "$(find -L "$notes" -path '*meetings*' -name '*.m4a' -size +0 2>/dev/null)" ]]; }
held() { grep -q 'Kapy Notes' <<<"$(systemd-inhibit --list --no-pager)"; }

# The control: the app's own small window at the top of the screen.
panel() {
  xwininfo -root -tree | awk -v id="\"$APP_ID\")" 'index($0, id) {
    for (i = 1; i <= NF; i++) if ($i ~ /^[0-9]+x[0-9]+\+-?[0-9]+\+-?[0-9]+$/) { split($i, g, /[x+]/); if (g[2] < 400) print $1, $i }
  }' | while read -r id geometry; do
    [[ "$(xwininfo -id "$id")" == *IsViewable* ]] && echo "$id $geometry" && break
  done
}

# The control, four times its size, in control.png for tesseract, and in
# grey negated in control-n.png: tesseract reads light words on the dark
# control from the first and dark words on a light button only from the
# second. Prints the control's x and y on the screen.
grab() {
  local id geometry w h x y
  read -r id geometry < <(panel) || return 1
  IFS='x+' read -r w h x y <<<"$geometry"
  import -window root -crop "${w}x${h}+${x}+${y}" +repage -resize 400% "$OUT/control.png"
  convert "$OUT/control.png" -colorspace Gray -negate "$OUT/control-n.png"
  echo "$x $y"
}
words() { for f in control control-n; do tesseract "$OUT/$f.png" - "${@}" 2>/dev/null; done; }

# Clicks the control's button whose words are $1, found by tesseract.
press() {
  local word="$1" x y box
  read -r x y < <(grab) || { echo "no control on screen to press $word in"; return 1; }
  box="$(words tsv | awk -F'\t' -v word="$word" '$12 == word { print $7, $8, $9, $10; exit }')"
  [[ -n "$box" ]] || { echo "no $word on the control"; return 1; }
  read -r bl bt bw bh <<<"$box"
  xdotool mousemove $((x + (bl + bw / 2) / 4)) $((y + (bt + bh / 2) / 4)) click 1
  echo "pressed $word"
}

shot() { import -window root "$OUT/$1.png"; }
open_bar() {
  local id geometry w h x y
  read -r id geometry < <(panel) || return 0
  IFS='x+' read -r w h x y <<<"$geometry"
  xdotool mousemove 0 899
  sleep 1
  xdotool mousemove $((x + w / 2)) $((y + h / 2))
  sleep 2
  grab >/dev/null && [[ "$(words | tr '\n' ' ')" == *Stop* ]] && return 0
  echo "not open under the pointer; clicking it"
  xdotool click 1
  sleep 2
}
says() { [[ "$(words | tr '\n' ' ')" == *"$1"* ]]; }

round() {
  local name="$1" app tone zoom
  say "$name"
  rm -rf "$notes/meetings"
  CI=true /snap/bin/kapy-notes >"$OUT/app-$name.log" 2>&1 &
  app=$!
  sleep 15
  paplay --device=speakers "$OUT/tone.wav" & tone=$!
  "$OUT/bin/zoom" --record --raw --client-name='Zoom Meeting' /dev/null & zoom=$!
  for _ in $(seq 20); do [[ -n "$(panel)" ]] && break; sleep 0.5; done
  sleep 2
  shot "$name-1-asked"
  check "$name: the call is asked about" '[[ -n "$(panel)" ]]'
  check "$name: nothing records while asking" '! recording'
  press Record || true
  sleep 6
  shot "$name-2-recording"
  if [[ "$name" == without-microphone ]]; then
    grab >/dev/null || true
    check "$name: Record records nothing" '! recording && ! written'
    check "$name: the control says where the microphone is turned on" 'says "Turn on the microphone"'
  else
    check "$name: Record records, confined" 'recording'
  fi
  if [[ "$name" == sleep-hold ]]; then
    check "$name: sleep is held off while recording" 'held'
  elif [[ "$name" == no-sleep-hold ]]; then
    check "$name: no hold on sleep without the sleep interfaces, and it records anyway" '! held && recording'
  fi
  if [[ "$name" != without-microphone ]]; then
    # While recording the control is a small bar that opens to Stop under
    # the pointer, as on a desktop, or when it is clicked.
    open_bar
    shot "$name-2-opened"
    press Stop || true
    sleep 5
    shot "$name-3-stopped"
    check "$name: Stop stops and keeps the recording" '! recording && written'
  fi
  kill "$zoom" "$tone" 2>/dev/null || true
  sleep 2
  kill "$app" 2>/dev/null || true
  pkill -u "$uid" -f "^/snap/kapy-notes/[^/]+/lib/kapynotes/kapynotes" || true
  sleep 3
}

sudo snap disconnect kapy-notes:shutdown 2>/dev/null || true
sudo snap disconnect kapy-notes:login-session-observe 2>/dev/null || true
round no-sleep-hold
check "the tray item registers, with the gnome platform's tray library" 'grep -q "^item " "$OUT/tray.log"'
sudo snap connect kapy-notes:shutdown
sudo snap connect kapy-notes:login-session-observe
round sleep-hold
sudo snap disconnect kapy-notes:audio-record
round without-microphone
sudo snap connect kapy-notes:audio-record

echo
if ((failed)); then echo "FAIL: $failed checks"; exit 1; fi
echo "PASS: meeting notes in the snap"
