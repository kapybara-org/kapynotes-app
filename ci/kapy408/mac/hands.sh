# Shared by look.sh and the by-hand step: real mouse presses, what the Mac's output
# plays, and checks that decide the job. Needs $O, within(), shot() and $rigdir.
CHECKS=/tmp/checks.txt; touch "$CHECKS"
hand() { within 60 /tmp/hand "$@" 2>&1; }
check() { # $1 name, $2 yes|no, $3 what was seen
  echo "CHECK $([ "$2" = yes ] && echo PASS || echo FAIL) $1: $3" | tee -a "$CHECKS" "$GITHUB_STEP_SUMMARY" "$O/checks.txt"; }
required() { # every name given has to have passed, and none failed
  local n bad=0
  for n in "$@"; do grep -q "^CHECK PASS $n:" "$CHECKS" || { echo "NOT PASSED: $n"; bad=1; }; done
  grep '^CHECK FAIL' "$CHECKS" && bad=1
  [ $bad = 0 ] && echo "every check passed"; return $bad; }
loud() { python3 -I "$rigdir/loud.py" "$1"; }
sounds() { loud "$1" | sed -n 's/.*, \([0-9]*\) of [0-9]* seconds with sound.*/\1/p'; }
hear_start() { # what the Mac plays goes to BlackHole, where the rig listens
  heard_out=$(SwitchAudioSource -c -t output); SwitchAudioSource -t output -s 'BlackHole 2ch' >/dev/null; sleep 1; }
hear_end() { SwitchAudioSource -t output -s "$heard_out" >/dev/null; }
hear_test() { # the rig hears a voice played and hears silence, or no Play can be judged by sound
  local i q v; hear_start
  for i in 1 2 3; do
    rm -f /tmp/q.wav /tmp/v.wav; hand rec /tmp/q.wav 3; osa 'tell application "System Events" to tell process "UserNotificationCenter" to click button "Allow" of window 1' >/dev/null
    ( say 'The rig listens to what this Mac plays, one two three four five.' ) & sp=$!; hand rec /tmp/v.wav 4; if type waitcap >/dev/null 2>&1; then waitcap "$sp" 30; else wait "$sp"; fi
    q=$(sounds /tmp/q.wav); v=$(sounds /tmp/v.wav); [ "${q:-9}" = 0 ] && [ "${v:-0}" -ge 2 ] && break
  done
  hear_end
  check "the rig hears" "$([ "${q:-9}" = 0 ] && [ "${v:-0}" -ge 2 ] && echo yes || echo no)" "${q:-?} s with sound in silence, ${v:-?} s of 4 while a voice speaks"; }
heard() { # $1 name, $2 how many 10 s stretches at most, then the press of Play: quiet before, sound after
  local n=$1 most=$2 tag before how s=0 i; shift 2; tag=$(echo "$n" | tr ' ' '-')
  hear_start; rm -f "/tmp/before.wav"; hand rec /tmp/before.wav 3; before=$(sounds /tmp/before.wav)
  how=$("$@")
  for i in $(seq 1 "$most"); do rm -f "$O/$tag.wav"; hand rec "$O/$tag.wav" 10 & sleep 3; [ "$i" = 1 ] && shot "$tag"; wait $!; s=$(sounds "$O/$tag.wav"); [ "${s:-0}" -ge 3 ] && break; done
  hear_end
  check "$n" "$([ "${before:-9}" = 0 ] && [ "${s:-0}" -ge 3 ] && echo yes || echo no)" "$how | sound before the press: ${before:-?} of 3 s; after it: $(loud "$O/$tag.wav") (stretch $i)"; }
