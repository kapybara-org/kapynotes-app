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
CALL_SECONDS = 60  # as film.ps1 runs Call.exe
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


def onsets(levels, ms, threshold, shortest=60, longest=200):
    """Where a beep starts: above the threshold for no longer than a beep
    lasts, so a voice crossing it isn't one."""
    found, start = [], None
    for i, level in enumerate(levels + [0]):
        if level > threshold and start is None:
            start = i
        elif level <= threshold and start is not None:
            if shortest <= (i - start) * ms <= longest:
                found.append(start * ms / 1000)
            start = None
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

    # Holes: the hum in every 50 ms of every piece, from half a second in
    # (while both captures start, a piece begins with a little silence,
    # printed) until the call ends (the recording runs on a few seconds after
    # it).
    lead = started - call_start
    for name, samples in tracks.items():
        hum = windows(samples, 250, 50)
        position, longest = 0.0, 0.0
        for at, length in pieces[name]:
            seconds = min(length / 1e6, CALL_SECONDS - lead - at / 1000)
            first, last = int((position + 0.5) / 0.05), int((position + seconds - 0.15) / 0.05)
            quiet = next((i for i in range(int(position / 0.05), len(hum)) if hum[i] >= 2e-3), None)
            if quiet is not None:
                print(f"{name}: a piece starts with {(quiet - position / 0.05) * 50:.0f} ms of silence")
            run = 0
            for i in range(first, min(last, len(hum))):
                run = run + 1 if hum[i] < 2e-3 else 0
                longest = max(longest, run * 0.05)
            position += length / 1e6
        say(longest <= 0.05, f"{name}: no hole (longest without the hum {longest * 1000:.0f} ms)")

    # Drift: each beep's place on one track against the other.
    beeps = {name: onsets(windows(samples, 2000, 5), 5, 0.02) for name, samples in tracks.items()}
    print(f"beeps: call {beeps['call']}, room {beeps['room']}")
    say(len(beeps["call"]) == len(beeps["room"]) == 4, "four beeps on each track")
    if beeps["call"] and len(beeps["call"]) == len(beeps["room"]):
        apart = [round((c - r) * 1000) for c, r in zip(beeps["call"], beeps["room"])]
        print(f"call minus room per beep, ms: {apart}")
        # The room comes through the cable, which delays it by tens of ms
        # that a real microphone doesn't: in step within 100 ms.
        say(max(abs(a) for a in apart) <= 100, "the tracks are in step, within 100 ms")
        # Each piece starts both tracks afresh: drift is within a piece.
        ends, at = [], 0.0
        for _, length in pieces["call"]:
            at += length / 1e6
            ends.append(at)
        piece_of = [next(i for i, end in enumerate(ends) if b < end) for b in beeps["call"]]
        drift = max(
            (max(group) - min(group)
             for group in ([a for a, p in zip(apart, piece_of) if p == i] for i in set(piece_of))
             if group),
            default=0)
        say(drift <= 20, f"no drift within a piece: {drift} ms at most")

    # You alone at 8 s, a 3 kHz tone from another process. The room hears
    # it. The call's track is everything the PC plays but Kapy Notes, as on a
    # Mac, and the cable "you" speak into is played to, so it hears it too:
    # printed, not judged.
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
