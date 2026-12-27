# The main window's tab and toolbar, read off the film in every frame it is in
# sight (KAP-1009's retake, KAP-1014): before the call, and from the call's
# end until Open is pressed. ffmpeg keeps only the frames that change; each
# is read with the Mac's own text recognition.
#
#   python3 strips.py <film.mov> <events.txt> <pointer> <out> <window-before> <window-after>
#
# A window is "x y w h" in points; the film is drawn 1:1 with the screen.
import os, re, subprocess, sys

film, events_file, pointer, out, before, after = sys.argv[1:7]
events = {}
for line in open(events_file):
    name, at = line.split()
    events.setdefault(name, int(at) / 1000)

tab = re.compile(r"welcome to|call at \d{1,2}:\d{2}")
date = re.compile(r"\b(mon|tue|wed|thu|fri|sat|sun)[a-z]* \d{1,2}\b")
control = re.compile(r"writing|notes are ready|what was said|recording|to-do")

def strips(name, start, end, window):
    if window == "none" or start is None or end is None or end <= start:
        return []
    x, y, w, h = map(int, window.split())
    folder = os.path.join(out, "strips", name)
    os.makedirs(folder, exist_ok=True)
    crop = f"crop={w - 170}:38:{x + 170}:{y + 14}"
    run = subprocess.run(
        ["ffmpeg", "-nostdin", "-hide_banner", "-y", "-i", film, "-vf",
         f"select='between(t,{start:.2f},{end:.2f})',{crop},mpdecimate=hi=768:lo=320:frac=0.1,showinfo",
         "-vsync", "vfr", os.path.join(folder, "%05d.png")],
        capture_output=True, text=True)
    times = [float(t) for t in re.findall(r"pts_time:([0-9.]+)", run.stderr)]
    files = sorted(f for f in os.listdir(folder) if f.endswith(".png"))
    return [(name, times[i] if i < len(times) else None, os.path.join(folder, f)) for i, f in enumerate(files)]

frames = strips("before", events.get("before", 0) + 0.5, events.get("call"), before)
frames += strips("after", (events.get("ended") or 0) + 2.0, events.get("open"), after)
read = {}
for i in range(0, len(frames), 50):
    chunk = [f for _, _, f in frames[i:i + 50]]
    lines = subprocess.run([pointer, "ocr", *chunk], capture_output=True, text=True).stdout.splitlines()
    for line in lines:
        f, dark, words = (line.split("\t", 2) + ["", ""])[:3]
        read[f] = (float(dark or 0), words)
clean = covered = 0
garbled = []
for name, at, f in frames:
    dark, said = read.get(f, (0, ""))
    words = said.lower()
    if tab.search(words) and date.search(words):
        clean += 1
    elif dark > 0.08 or control.search(words):
        covered += 1
    else:
        garbled.append((name, at, f, said))
in_sight = {n: sum(1 for m, _, _ in frames if m == n) for n in ("before", "after")}
summary = (f"{len(frames)} different frames in sight ({in_sight['before']} before the call, "
           f"{in_sight['after']} from its end to Open): {clean} clean, {covered} under the control, "
           f"read off every changed frame")
if not frames:
    print("FAIL the tab and the toolbar: no frame of the window in sight to read")
elif garbled:
    print(f"FAIL the tab and the toolbar: {summary}, {len(garbled)} not clean")
    for name, at, f, words in garbled[:12]:
        keep = os.path.join(out, f"strip-{name}-{(at or 0):07.2f}.png")
        subprocess.run(["cp", f, keep])
        print(f"  {name} at {(at or 0):.2f} s: {words!r}")
else:
    print(f"PASS the tab and the toolbar read clean: {summary}")
for name, at, f in frames[:1] + frames[-1:]:
    print(f"  read at {(at or 0):.2f} s: {read.get(f, (0, ''))[1]!r}")
