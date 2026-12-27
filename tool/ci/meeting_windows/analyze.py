"""The Windows meeting film's recording, compared (KAP-1009), CI only.

    python analyze.py <film output folder>

Reads kept/meeting.json, kept/call.m4a and kept/room.m4a (decoded with
ffmpeg), call.log and film.log, and checks: the 250 Hz hum is in every
moment of every piece on both tracks (no holes); the 2 kHz beeps land at the
same place on both tracks (no drift); the 5 kHz tone played while off the
record is in neither; the room hears the 3 kHz tone played into it; the
off-the-record time covers the lines said then.
Prints PASS and FAIL lines; exits 1 on a FAIL.
"""
import json
import math
import re
import subprocess
import sys
from datetime import datetime
from pathlib import Path

RATE = 16000
failures = 0


def say(ok, what):
    global failures
    print(("PASS " if ok else "FAIL ") + what)
    if not ok:
        failures += 1


def decode(path):
    raw = subprocess.run(
        ["ffmpeg", "-loglevel", "error", "-i", str(path), "-ac", "1", "-ar", str(RATE),
         "-f", "f32le", "-"], check=True, capture_output=True).stdout
    import array
    samples = array.array("f")
    samples.frombytes(raw)
    return samples


def goertzel(samples, start, count, hertz):
    k = 2 * math.cos(2 * math.pi * hertz / RATE)
    a = b = 0.0
    for i in range(start, min(start + count, len(samples))):
        a, b = samples[i] + k * a - b, a
    return math.sqrt(max(0.0, a * a + b * b - k * a * b)) / max(1, count)


def windows(samples, hertz, ms):
    step = RATE * ms // 1000
    return [goertzel(samples, i, step, hertz) for i in range(0, len(samples) - step, step)]


def onsets(levels, ms, threshold):
    found, above = [], False
    for i, level in enumerate(levels):
        if level > threshold and not above:
            found.append(i * ms / 1000)
        above = level > threshold
    return found


def main():
    out = Path(sys.argv[1])
    kept = out / "kept"
    if not (kept / "meeting.json").exists():
        say(False, "a recording was kept")
        sys.exit(1)
    manifest = json.loads((kept / "meeting.json").read_text())
    started = datetime.fromisoformat(manifest["startedAt"].replace("Z", "+00:00")).timestamp()
    call_log = (out / "call.log").read_text()
    call_start = int(re.search(r"unix ms (\d+)", call_log).group(1)) / 1000
    print(f"recording started {started - call_start:.3f} s after the call")
    tracks = {name: decode(kept / f"{name}.m4a") for name in ("call", "room")}
    pieces = manifest["pieceList"]
    for name, samples in tracks.items():
        print(f"{name}: {len(samples) / RATE:.3f} s, pieces {pieces[name]}")

    # Off the record, in the call's time.
    room_pieces = pieces["room"]
    gaps = []
    for (at_a, length_a), (at_b, _) in zip(room_pieces, room_pieces[1:]):
        gaps.append((started - call_start + (at_a / 1000) + length_a / 1e6,
                     started - call_start + at_b / 1000))
    for gap in gaps:
        print(f"not recorded from {gap[0]:.2f} to {gap[1]:.2f} s of the call")
    off = [g for g in gaps if g[1] - g[0] > 2]
    say(len(off) == 1, f"one stretch off the record ({len(off)})")
    if off:
        start, end = off[0]
        say(start < 29 and end > 36,
            f"the lines said off the record (29 to 36 s) are inside it ({start:.2f} to {end:.2f})")

    # Holes: the hum in every 50 ms of every piece, a little in from its ends.
    for name, samples in tracks.items():
        hum = windows(samples, 250, 50)
        position, longest = 0.0, 0.0
        for _, length in pieces[name]:
            seconds = length / 1e6
            first, last = int((position + 0.15) / 0.05), int((position + seconds - 0.15) / 0.05)
            run = 0
            for i in range(first, min(last, len(hum))):
                run = run + 1 if hum[i] < 2e-3 else 0
                longest = max(longest, run * 0.05)
            position += seconds
        say(longest <= 0.05, f"{name}: no hole (longest without the hum {longest * 1000:.0f} ms)")

    # Drift: each beep's place on one track against the other.
    beeps = {name: onsets(windows(samples, 2000, 5), 5, 0.02) for name, samples in tracks.items()}
    print(f"beeps: call {beeps['call']}, room {beeps['room']}")
    say(len(beeps["call"]) == len(beeps["room"]) == 4, "four beeps on each track")
    if beeps["call"] and len(beeps["call"]) == len(beeps["room"]):
        apart = [round((c - r) * 1000) for c, r in zip(beeps["call"], beeps["room"])]
        drift = max(apart) - min(apart)
        print(f"call minus room per beep, ms: {apart}")
        say(max(abs(a) for a in apart) <= 40, "the tracks are in step, within 40 ms")
        say(drift <= 20, f"no drift: {drift} ms from first beep to last")

    # You alone at 8 s, a 3 kHz tone from another process. The room hears
    # it. The call's track is everything the PC plays but Kapy Notes, as on a
    # Mac, and the cable "you" speak into is played to, so it hears it too:
    # printed, not judged.
    lead = started - call_start
    first = pieces["room"][0][1] / 1e6
    if lead < 8 and 8.3 < lead + first:
        at, count = int((8.05 - lead) * RATE), int(0.2 * RATE)
        room_level = goertzel(tracks["room"], at, count, 3000)
        call_level = goertzel(tracks["call"], at, count, 3000)
        print(f"3 kHz at 8 s: room {room_level:.1e}, call {call_level:.1e}")
        say(room_level > 2e-2, "the room hears you")
    else:
        say(False, f"recording under way at 8 s (started {lead:.2f} s in)")

    # Off the record: the 5 kHz tone is in neither.
    for name, samples in tracks.items():
        loudest = max(windows(samples, 5000, 50) or [0])
        say(loudest < 5e-3, f"{name}: nothing of the off-the-record tone ({loudest:.1e})")

    print(f"== {failures} failed")
    sys.exit(1 if failures else 0)


main()
