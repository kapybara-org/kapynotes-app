#!/bin/bash
# The live control on GNOME on Wayland (KAP-1009), where it is a notification
# with buttons: GNOME Shell headless with a virtual monitor, PipeWire, the
# Linux release bundle, and a stand-in Zoom call.
#
#   flutter build linux --release
#   docker build -t kapy-gnome tool/ci/meeting_linux/gnome
#   docker run --rm -u 1000 -v $PWD/tool/ci/meeting_linux/gnome:/w:ro \
#     -v $PWD/linux/runner/resources:/res:ro \
#     -v $PWD/build/linux/x64/release/bundle:/app:ro -v <dir>:/out \
#     kapy-gnome dbus-run-session -- bash /w/gnome.sh
#
# Buttons are pressed as GNOME's own buttons press them (the notification
# action's activate()), through Shell's Eval, which --unsafe-mode allows.
# Screens are saved to /out. Then the app starts again on a session bus with
# no notification server: nothing can show, so nothing may ask or record.
set -u
export XDG_RUNTIME_DIR=/tmp/xdg HOME=/tmp/home WAYLAND_DISPLAY=wayland-0
# Every copy started below is on CI and sends no usage counts: the container
# doesn't pass the runner's CI=true on.
export CI=true
mkdir -p $XDG_RUNTIME_DIR $HOME && chmod 700 $XDG_RUNTIME_DIR
# dconf, started by the bus, has to write where gsettings reads.
dbus-update-activation-environment HOME XDG_RUNTIME_DIR
dbus-daemon --session --address=unix:path=/tmp/system_bus --fork --print-pid >/dev/null
export DBUS_SYSTEM_BUS_ADDRESS=unix:path=/tmp/system_bus
MUTTER_DEBUG=focus,startup gnome-shell --headless --wayland --unsafe-mode --virtual-monitor 1440x900 >/out/shell.log 2>&1 &
for _ in $(seq 30); do [[ -S $XDG_RUNTIME_DIR/wayland-0 ]] && break; sleep 1; done
sleep 3
# Every notification signal, for when a check fails.
dbus-monitor --session "type='signal',interface='org.freedesktop.Notifications'" >/out/notifications.log 2>&1 &
pipewire >/tmp/pw.log 2>&1 & sleep 1
wireplumber >/tmp/wp.log 2>&1 & sleep 1
pipewire-pulse >/tmp/pwp.log 2>&1 & sleep 2
pactl load-module module-null-sink sink_name=speakers >/dev/null
pactl load-module module-null-sink sink_name=room >/dev/null
pactl load-module module-remap-source master=room.monitor source_name=mic >/dev/null
pactl set-default-sink speakers
pactl set-default-source mic
# The app as installed: its name and icon on the notification come from here.
apps=$HOME/.local/share/applications icons=$HOME/.local/share/icons/hicolor/128x128/apps
mkdir -p $apps $icons /tmp/bin
sed 's|^Exec=kapynotes|Exec=/app/kapynotes|' /res/com.kapybara.kapynotes.desktop >$apps/com.kapybara.kapynotes.desktop
cp /res/icons/128.png $icons/com.kapybara.kapynotes.png
# Past the first-run pages, as an everyday install is, so Open shows the note.
mkdir -p $HOME/.local/share/com.kapybara.kapynotes
echo '{"onboarding.v1":1,"setup.v1":true}' >$HOME/.local/share/com.kapybara.kapynotes/kapy-notes.json
# The call app: a recorder under its own program name, as a real one has.
cp "$(command -v pacat)" /tmp/bin/zoom
cp "$(command -v pacat)" /tmp/bin/callapp
python3 -c "
import numpy as np, wave
t = np.arange(16000 * 150) / 16000
w = wave.open('/tmp/tone.wav', 'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000)
w.writeframes((0.3 * np.sin(2 * np.pi * 440 * t) * 32767).astype('<i2').tobytes())"

failed=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; failed=$((failed + 1)); fi; }
ev() { gdbus call --session --dest org.gnome.Shell --object-path /org/gnome/Shell --method org.gnome.Shell.Eval "$1"; }
shot() { gdbus call --session --dest org.gnome.Shell.Screenshot --object-path /org/gnome/Shell/Screenshot --method org.gnome.Shell.Screenshot.Screenshot false false "/out/$1.png" >/dev/null; }
# Every notification: source: title / body [buttons] resident
notes() { ev "Main.messageTray.getSources().map(s => s.title + ': ' + s.notifications.map(n => n.title + ' / ' + (n.body || '').split(String.fromCharCode(10)).join(' ¶ ') + ' [' + n.actions.map(a => a.label).join(',') + ']' + (n.resident ? ' resident' : '')).join(' ;; ')).join(' || ')"; }
press() { ev "(() => { for (const s of Main.messageTray.getSources()) for (const n of s.notifications) for (const a of n.actions) if (a.label === '$1') { a.activate(); if (!n.resident) n.destroy(); return 'pressed $1'; } return 'no $1'; })()"; }
# Critical notifications: GNOME shows them unfolded, buttons and all, and
# never lets them expire.
urgent() { ev "Main.messageTray.getSources().flatMap(s => s.notifications).filter(n => n.urgency === 3).map(n => n.title).join(';')"; }
# A real click on a banner's button, with a virtual pointer: the press then
# carries an input event's time, which GNOME's activation token takes, as it
# does from a person's click.
click() {
  local find="const {St, Clutter, GLib} = imports.gi; const b = Main.messageTray._banner; const find = a => { if (a instanceof St.Button && a.label === '$1') return a; for (const c of a.get_children()) { const f = find(c); if (f) return f; } return null; }; const btn = b && find(b);"
  ev "(() => { $find if (!btn) return 'no $1'; const [x, y] = btn.get_transformed_position(); const [w, h] = btn.get_transformed_size(); const seat = global.stage.context.get_backend().get_default_seat(); global._kapyPointer ??= seat.create_virtual_device(Clutter.InputDeviceType.POINTER_DEVICE); global._kapyPointer.notify_absolute_motion(GLib.get_monotonic_time(), x + w / 2, y + h / 2); return ''; })()" >/dev/null
  sleep 0.3
  ev "(() => { $find const [x, y] = global.get_pointer(); const over = global.stage.get_actor_at_pos(Clutter.PickMode.REACTIVE, x, y); if (!btn || !(over === btn || btn.contains(over))) return 'not over $1'; global._kapyPointer.notify_button(GLib.get_monotonic_time(), Clutter.BUTTON_PRIMARY, Clutter.ButtonState.PRESSED); return 'pressing $1'; })()"
  sleep 0.1
  ev "(() => { const {Clutter, GLib} = imports.gi; global._kapyPointer.notify_button(GLib.get_monotonic_time(), Clutter.BUTTON_PRIMARY, Clutter.ButtonState.RELEASED); return ''; })()" >/dev/null
}
# The banner on screen now, by its title, or nothing once it has gone to
# the list.
banner() { ev "(() => { const t = Main.messageTray; return t._notificationState !== 0 && t._notification ? t._notification.title : ''; })()"; }
dismiss() { ev "(() => { for (const s of Main.messageTray.getSources()) for (const n of s.notifications) if (n.resident) { n.destroy(2); return 'dismissed'; } return 'none'; })()"; }
recording() { pgrep -x ffmpeg >/dev/null || pactl list source-outputs | grep -q 'application.name = "Kapy Notes"'; }
written() { find $HOME/.local/share -path '*meetings*' -name '*.m4a' -size +0 2>/dev/null | grep -q .; }
# The pointer starts in the top left corner, whose hot corner would hold it
# there and open the overview.
ev "new imports.gi.Gio.Settings({schema_id: 'org.gnome.desktop.interface'}).set_boolean('enable-hot-corners', false); Main.overview.hide(); ''" >/dev/null

start() {
  env $1 GDK_BACKEND=wayland /app/kapynotes >"/out/app-$2.log" 2>&1 &
  app=$!
  sleep 15
  paplay /tmp/tone.wav & tone=$!
  /tmp/bin/zoom --record --raw --client-name='ZOOM VoiceEngine' /dev/null & zoom=$!
  sleep 5
}
end() { kill $zoom $tone 2>/dev/null; sleep 2; kill $app; wait $app 2>/dev/null; }

echo "=================== GNOME"
start "" gnome
n=$(notes); echo "$n"
check "the call is asked about, with Not now and Record" '[[ $n == *"Kapy Notes: A call in Zoom"*"[Not now,Record]"* ]]'
check "nothing records while asking" '! recording'
check "the question is critical: its buttons show without hovering" '[[ $(urgent) == *"A call in Zoom"* ]]'
shot 1-asked
press Record >/dev/null; sleep 6
n=$(notes); echo "$n"; shot 3-recording
check "recording, with a notification that stays, Off the record and Stop" '[[ $n == *"Recording / "*"[Off the record,Stop] resident"* ]] && recording'
for _ in $(seq 20); do [[ $(banner) != *Recording* ]] && break; sleep 0.5; done
b=$(banner); n=$(notes); echo "banner: $b"; shot 3a-banner-gone
check "the recording's banner goes after its seconds, never over the window's top, and the notification stays in the list with Stop" '[[ $b != *Recording* && $n == *"Recording / "*"[Off the record,Stop] resident"* ]] && recording'
press 'Off the record' >/dev/null; sleep 3
n=$(notes); echo "$n"; shot 4-off
check "off the record: Resume and Stop, and nothing is captured" '[[ $n == *"Off the record / Nothing is recorded [Resume,Stop] resident"* ]] && ! recording'
press Resume >/dev/null; sleep 3
check "Resume records again" 'recording'
dismiss >/dev/null; sleep 2
n=$(notes); echo "$n"
check "a dismissed recording notification comes straight back" '[[ $n == *"Recording / "*"[Off the record,Stop] resident"* ]] && recording'
press Stop >/dev/null; sleep 4
n=$(notes); echo "$n"; shot 5-stopped
check "Stop stops, takes the notification away and keeps the recording" '[[ $n != *"Recording"* ]] && ! recording && written'
# After the call: Writing, then what the note holds, with Open as the
# notification's button. Open brings the app's window forward, with the
# token GNOME hands over for it.
for _ in $(seq 40); do n=$(notes); [[ $n == *"Open]"* ]] && break; sleep 0.5; done
echo "$n"; shot 5a-ready
u=$(urgent)
check "after the call, the note's notification with Open, showing at once" '[[ $n == *"Open]"* && ( $u == *"ready"* || $u == *"written down"* || $u == *"kept in a note"* ) ]]'
# Away from the app, as when the person is in another one: its window loses
# the focus, which only an activation can give back.
ev "global.display.unset_input_focus(global.get_current_time()); ''" >/dev/null
sleep 1
before=$(ev "(() => { const w = global.display.focus_window; return w ? String(w.get_pid()) : 'none'; })()")
echo "focused before Open: $before"
click Open; sleep 3
n=$(notes); echo "$n"; shot 5b-opened
front=$(ev "(() => { const w = global.display.focus_window; return (w ? w.get_pid() + ' ' + w.minimized + ' ' + w.get_title() : 'none') + ' overview ' + Main.overview.visible; })()")
echo "focused after Open: $front"
check "Open brings the app's window forward and the notification goes" '[[ $before != *"$app"* && $front == *"\"$app false"* && $front == *"overview false"* && $n != *"Open]"* ]]'
kill $zoom; sleep 4
/tmp/bin/zoom --record --raw --client-name='ZOOM VoiceEngine' /dev/null & zoom=$!
sleep 5
n=$(notes); echo "$n"
check "the next call is asked about" '[[ $n == *"A call in Zoom"*"[Not now,Record]"* ]]'
# A call that drops the microphone for a moment is still the call: the
# recorder waits 5 s (callEndGrace) before it counts as ended.
kill $zoom; sleep 8
n=$(notes); echo "$n"
check "a question whose call ends is taken back" '[[ $n != *"A call in Zoom"* ]] && ! recording'

# GNOME's Settings › Notifications › Kapy Notes switched off mid-recording:
# GNOME stops drawing the notification and says nothing, so the recording
# stops and is kept.
apps_key=org.gnome.desktop.notifications.application:/org/gnome/desktop/notifications/application/com-kapybara-kapynotes/
rm -rf $HOME/.local/share/com.kapybara.kapynotes/meetings
/tmp/bin/zoom --record --raw --client-name='ZOOM VoiceEngine' /dev/null & zoom=$!
sleep 5
press Record >/dev/null; sleep 4
check "recording again, from the next call's question" 'recording'
gsettings set $apps_key enable false
sleep 3
n=$(notes); echo "$n"
check "notifications switched off mid-recording: it stops and keeps what it had" '[[ $n != *"Recording"* ]] && ! recording && written'
end
rm -rf $HOME/.local/share/com.kapybara.kapynotes/meetings

echo "=================== notifications switched off"
start "" off
sleep 10
n=$(notes); shot 6-off
check "switched off for Kapy Notes: nothing asks and nothing records 15 s into a call" '[[ $n != *"Kapy Notes"* ]] && ! recording && ! written'
end
gsettings set $apps_key enable true

echo "=================== an app that isn't a known caller"
# It counts once it has listened and played for 3 s each: a running stream
# plays, silent or not, as a call with nobody speaking yet does.
env GDK_BACKEND=wayland /app/kapynotes >/out/app-unknown.log 2>&1 &
app=$!
sleep 15
/tmp/bin/callapp --record --raw --client-name='Call App' /dev/null & zoom=$!
sleep 8
n=$(notes); echo "$n"
check "an app that only listens is not asked about" '[[ $n != *"Call App"* ]] && ! recording'
/tmp/bin/callapp --playback --raw --client-name='Call App' /dev/zero & tone=$!
sleep 6
n=$(notes); echo "$n"
check "once it plays too, silence included, it is asked about, and nothing records while it asks" '[[ $n == *"A call in Call App"*"[Not now,Record]"* ]] && ! recording'
end

echo "=================== no notification server"
dbus-daemon --session --address=unix:path=/tmp/bare_bus --fork --print-pid >/dev/null
start DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/bare_bus bare
sleep 10
n=$(notes); shot 7-bare
check "nothing asks and nothing records 15 s into a call" '[[ $n != *"Kapy Notes"* ]] && ! recording && ! written'
end
echo "== $failed failed"
exit $((failed > 0))
