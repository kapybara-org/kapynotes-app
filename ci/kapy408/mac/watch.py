#!/usr/bin/env python3
# Poll the app's temporary folder and its images folder about every 20 ms.
# Usage: watch.py LOG FLAG AFTER_SECONDS CONTAINER [EXTRA_DIR ...]
# The shell creates FLAG at the mouse click. This keeps going until that
# file is AFTER_SECONDS old, then writes one TRACE line.
import os
import sys
import time

log_path, flag, after = sys.argv[1], sys.argv[2], float(sys.argv[3])
container = sys.argv[4]
extras = sys.argv[5:]

temps = [
    os.path.join(container, "Data", "tmp"),
    os.path.join(container, "Data", "Library", "Caches"),
    "/tmp",
    os.environ.get("TMPDIR", "/tmp"),
] + extras
seen_dirs = []
for d in temps:
    if d and d not in seen_dirs:
        seen_dirs.append(d)

support = os.path.join(container, "Data", "Library", "Application Support")
out = open(log_path, "w", buffering=1)
out.write("watching temps: %s\n" % ", ".join(seen_dirs))
out.write("watching images under: %s\n" % support)

voice = {}  # path -> list of (t, size) ; size -1 means gone
images = {}  # path -> list of (t, size), only files absent from the first poll
last = {}
last_img = {}
image_baseline = None
flag_at = None
t0 = time.time()
last_tick = time.perf_counter()


def stamp():
    return time.time()


def voice_now():
    found = {}
    for d in list(seen_dirs):
        if not os.path.isdir(d):
            continue
        try:
            names = os.listdir(d)
        except OSError:
            continue
        for name in names:
            if not name.startswith("voice-"):
                continue
            path = os.path.join(d, name)
            try:
                found[path] = os.stat(path).st_size
            except OSError:
                found[path] = -1
    return found


def images_now():
    found = {}
    if not os.path.isdir(support):
        return found
    for dirpath, dirnames, filenames in os.walk(support):
        rel = dirpath[len(support):]
        if rel.count(os.sep) > 5:
            dirnames[:] = []
            continue
        if os.path.basename(dirpath) != "images" and "/images/" not in dirpath.replace("\\", "/"):
            continue
        for name in filenames:
            if name.endswith(".tmp"):
                continue
            path = os.path.join(dirpath, name)
            try:
                found[path] = os.stat(path).st_size
            except OSError:
                found[path] = -1
    return found


while True:
    now = stamp()
    tick = time.perf_counter()
    gap_ms = (tick - last_tick) * 1000
    last_tick = tick
    if gap_ms > 80 and now - t0 > 0.1:
        out.write("%.3f poll gap %.0f ms\n" % (now, gap_ms))

    cur = voice_now()
    for path, size in cur.items():
        voice.setdefault(path, []).append((now, size))
        if last.get(path) != size:
            out.write("%.3f voice %s %s\n" % (now, size, path))
            last[path] = size
    for path in list(last):
        if path not in cur and last[path] != -1:
            voice.setdefault(path, []).append((now, -1))
            out.write("%.3f voice gone %s\n" % (now, path))
            last[path] = -1

    cur_i = images_now()
    if image_baseline is None:
        image_baseline = set(cur_i)
        out.write("%.3f images already there: %d\n" % (now, len(image_baseline)))
    for path, size in cur_i.items():
        if path in image_baseline:
            continue
        images.setdefault(path, []).append((now, size))
        if last_img.get(path) != size:
            out.write("%.3f images %s %s\n" % (now, size, path))
            last_img[path] = size

    if flag_at is None and os.path.exists(flag):
        try:
            flag_at = float(open(flag).read().strip())
        except ValueError:
            flag_at = now
        out.write("%.3f FLAG %.3f\n" % (now, flag_at))
    if flag_at is not None and now - flag_at >= after:
        break
    # The click helper is itself capped at 60 s, so keep watching past that.
    if flag_at is None and now - t0 > 90:
        out.write("%.3f no click flag, stopping\n" % now)
        break
    time.sleep(0.02)


def size_at(samples, when):
    last_size = None
    for t, size in samples:
        if t <= when:
            last_size = size
        else:
            break
    return last_size


def last_change_ms(samples, click):
    """Milliseconds from the click to the last size change. Negative means
    the file had already stopped growing before Stop."""
    prev = None
    last_t = None
    for t, size in samples:
        if size < 0:
            continue
        if prev is None or size != prev:
            last_t = t
            prev = size
    if last_t is None:
        return "none"
    return str(int((last_t - click) * 1000))


click = flag_at if flag_at is not None else t0
# The voice file this note was writing: the one present just before the click,
# else the one that appeared soonest after it.
before = []
after_appear = []
for path, samples in voice.items():
    prior = [(t, s) for t, s in samples if t <= click and s >= 0]
    if prior:
        before.append((prior[-1][0], path, samples))
    else:
        later = [(t, s) for t, s in samples if t > click and s >= 0]
        if later:
            after_appear.append((later[0][0], path, samples))
chosen = None
late_ms = "no"
if before:
    before.sort()
    chosen = before[-1][1]
    samples = before[-1][2]
elif after_appear:
    after_appear.sort()
    chosen = after_appear[0][1]
    samples = after_appear[0][2]
    late_ms = str(int((after_appear[0][0] - click) * 1000))
else:
    samples = []
voice_samples = samples

if chosen:
    sizes = [s for t, s in samples if s >= 0]
    before_size = size_at(samples, click - 0.02)
    at_click = size_at(samples, click + 0.03)
    gone = [t for t, s in samples if s < 0 and t >= click]
    gone_ms = str(int((gone[0] - click) * 1000)) if gone else "never"
    name = os.path.basename(chosen)
    before_s = "none" if before_size is None else str(before_size)
    at_s = "none" if at_click is None else str(at_click)
    max_s = str(max(sizes)) if sizes else "none"
else:
    name, before_s, at_s, max_s, gone_ms = "none", "none", "none", "none", "never"

new_images = []
img_done_ms = "none"
for path, img_samples in images.items():
    later = [(t, s) for t, s in img_samples if s >= 0]
    if later:
        new_images.append("%s:%s@%d" % (path, later[-1][1], int((later[0][0] - click) * 1000)))
    ms = last_change_ms(img_samples, click)
    if ms != "none" and (img_done_ms == "none" or int(ms) > int(img_done_ms)):
        img_done_ms = ms
img = ",".join(new_images) if new_images else "none"
done_ms = last_change_ms(voice_samples, click) if chosen else "none"
line = "TRACE voice=%s before=%s at_click=%s max=%s gone_ms=%s late_ms=%s done_ms=%s images=%s img_done_ms=%s" % (
    name, before_s, at_s, max_s, gone_ms, late_ms, done_ms, img, img_done_ms)
out.write(line + "\n")
print(line)
out.close()
