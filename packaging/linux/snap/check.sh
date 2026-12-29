#!/usr/bin/env bash
#
# Installs a packed snap on this Ubuntu machine and checks that it comes up
# confined and keeps its notes:
#
#   packaging/linux/snap/check.sh <kapy-notes_<version>_<arch>.snap> <out-dir>
#
# snap.yml runs it on GitHub's Ubuntu 24.04 runner, as the user, with sudo
# for snap itself. The machine must hold no kapy-notes snap and no
# ~/.local/share/com.kapybara.kapynotes of its own: the check removes both.
# With no display it starts its own Xvfb, and with no login session, a
# lingering user manager (dbus-user-session).
#
# The snap gets kapynotes-data connected, as the store's auto-connection
# would, and then must:
#   - still be running after CHECK_SECONDS (25), with a window whose
#     WM_CLASS is com.kapybara.kapynotes, run strictly confined;
#   - keep its notes in ~/.local/share/com.kapybara.kapynotes, through the
#     link shared-notes makes;
#   - hand a second launch to the running copy, and exit 0 within 5
#     seconds;
#   - log no MissingPluginException, no library that failed to load and no
#     abort;
#   - exit within 5 seconds of SIGTERM;
#   - after the same snap is installed again as a new revision, as a store
#     refresh does, run again on the same notes.
# A screenshot goes to <out-dir>/<step>.png, the app's output to
# <out-dir>/<step>.log.

set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <kapy-notes_<version>_<arch>.snap> <out-dir>" >&2
  exit 1
fi

SNAP_FILE="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
OUT="$2"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
APP_ID="com.kapybara.kapynotes"
CHECK_SECONDS="${CHECK_SECONDS:-25}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
notes="$HOME/.local/share/$APP_ID"

started=()
cleanup() { if ((${#started[@]})); then kill -KILL "${started[@]}" 2>/dev/null || true; fi; }
trap cleanup EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
say() { printf '\n== %s\n' "$*"; }

say "a clean machine"
sudo snap remove --purge kapy-notes >/dev/null 2>&1 || true
rm -rf "$notes"

# snap run puts the app in a scope of its own through the user's systemd,
# so a machine with no login session, such as a CI runner, gets one: a
# lingering user manager, with its session bus.
uid="$(id -u)"
export XDG_RUNTIME_DIR="/run/user/$uid"
if [[ ! -S "$XDG_RUNTIME_DIR/bus" ]]; then
  sudo loginctl enable-linger "$(id -un)"
  for _ in $(seq 50); do [[ -S "$XDG_RUNTIME_DIR/bus" ]] && break; sleep 0.2; done
  [[ -S "$XDG_RUNTIME_DIR/bus" ]] || fail "no user session bus at $XDG_RUNTIME_DIR/bus"
fi
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
if [[ -z "${DISPLAY:-}" ]]; then
  Xvfb :95 -screen 0 1280x800x24 -nolisten tcp &
  started+=("$!")
  export DISPLAY=:95
fi
sleep 2

install_snap() {
  sudo snap install --dangerous "$SNAP_FILE"
  sudo snap connect kapy-notes:kapynotes-data
  snap list kapy-notes | tail -1
}

shot() {
  command -v xwd >/dev/null || return 0
  xwd -root -silent >"$OUT/$1.xwd" && python3 "$here/../xwd2png.py" "$OUT/$1.xwd" "$OUT/$1.png" && rm -f "$OUT/$1.xwd" || true
}

# The confined process itself: snap run execs into the binary.
app_pid() { pgrep -u "$uid" -f "^/snap/kapy-notes/[^/]+/lib/kapynotes/kapynotes" | head -1 || true; }

# start <step>: starts the app, waits CHECK_SECONDS and checks it is up.
start() {
  local step="$1" pid
  /snap/bin/kapy-notes >"$OUT/$step.log" 2>&1 &
  started+=("$!")
  sleep "$CHECK_SECONDS"
  pid="$(app_pid)"
  [[ -n "$pid" ]] || { cat "$OUT/$step.log" >&2; fail "$step: not running after $CHECK_SECONDS s"; }
  grep -q 'snap.kapy-notes.kapy-notes (enforce)' "/proc/$pid/attr/current" ||
    fail "$step: not confined: $(cat "/proc/$pid/attr/current")"
  grep -qF "\"$APP_ID\")" <<<"$(xwininfo -root -tree)" || fail "$step: no window with WM_CLASS $APP_ID"
  shot "$step"
  if grep -E 'MissingPluginException|cannot open shared object|terminate called|Aborted' "$OUT/$step.log"; then
    fail "$step: see $step.log"
  fi
  echo "$step: running as $pid, confined"
}

# The ids of the notes in the notes file, never their text.
note_ids() {
  python3 -c 'import json, sys
d = json.load(open(sys.argv[1]))
print(" ".join(sorted(n["id"] for n in d["notes.v2"]["notes"])))' "$notes/kapy-notes.json"
}

stop() {
  local step="$1" pid waited=0
  pid="$(app_pid)"
  kill -TERM "$pid"
  while kill -0 "$pid" 2>/dev/null; do
    ((waited < 50)) || fail "$step: still running 5 s after SIGTERM"
    sleep 0.1
    waited=$((waited + 1))
  done
  echo "$step: quit"
}

say "first start"
install_snap
start first
link="$HOME/snap/kapy-notes/current/.local/share/$APP_ID"
[[ -L "$link" && "$(readlink "$link")" == "$notes" ]] || fail "the snap's notes folder is not linked to $notes"
[[ -s "$notes/kapy-notes.json" ]] || fail "no notes in $notes"
echo "notes in $notes"

say "a second launch hands over"
begun="$(date +%s%N)"
timeout 5 /snap/bin/kapy-notes >"$OUT/second.log" 2>&1 || fail "the second launch did not exit 0 within 5 s"
echo "second launch exited 0 in $((($(date +%s%N) - begun) / 1000000)) ms"
[[ "$(pgrep -u "$uid" -cf "^/snap/kapy-notes/[^/]+/lib/kapynotes/kapynotes")" == 1 ]] || fail "two copies running"

stop first
before="$(note_ids)"
[[ -n "$before" ]] || fail "no notes in kapy-notes.json"

say "a refresh to a new revision"
install_snap
start refreshed
[[ -L "$HOME/snap/kapy-notes/current/.local/share/$APP_ID" ]] || fail "the new revision lost the link"
stop refreshed
[[ "$(note_ids)" == "$before" ]] || fail "the refresh changed the notes: $before became $(note_ids)"
echo "the same notes: $before"

echo
echo "PASS: $(basename "$SNAP_FILE")"
