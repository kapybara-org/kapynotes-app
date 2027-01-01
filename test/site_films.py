import json
import os
from pathlib import Path
import subprocess
import sys

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFont


raw = Path(os.environ["FILMS"])
assets = Path(sys.argv[1])
output = Path(sys.argv[2])
sheets = output / "sheets"
films = output / "films"
for folder in (sheets, films):
    folder.mkdir(parents=True, exist_ok=True)

specs = {
    "calendar-wide": ("hero/page-calendar.png", (0, 44, 1832, 1196), 18, [0, 32, 48, 59, 60, 79]),
    "calendar-phone": ("hero/phone-calendar.png", (0, 0, 780, 1688), 22, [0, 13, 23, 35, 43, 47, 48, 79]),
    "week-wide": ("pages/calendar/week.webp", (124, 262, 2084, 1338), 15, [0, 30, 50, 79]),
    "todos-wide": ("hero/page-todos.png", (224, 264, 1384, 784), 14, [0, 30, 79]),
    "todos-phone": ("hero/phone-todos.png", (32, 314, 716, 1076), 14, [0, 79]),
    "voice-wide": ("pages/voice-notes/post-1440.webp", (40, 32, 1090, 344), 14, [0, 30, 79]),
    "voice-phone": ("pages/voice-notes/post-390.webp", (24, 26, 636, 342), 14, [0, 30, 79]),
}
day_file = "pages/calendar/phone-day.webp"
day_crop = (112, 118, 552, 982)


def box(rect):
    x, y, w, h = rect
    return (x, y, x + w, y + h)


def fit(im, size):
    return im.resize(size, Image.Resampling.LANCZOS)


def voice(im, phone, draft, size):
    card = Image.new("RGB", size, "white")

    def strip(rect, top, width, left=None):
        part = im.crop(rect)
        left = (size[0] - width) // 2 if left is None else left
        height = round(part.height * width / part.width)
        assert left + width <= card.width and top + height <= card.height
        card.paste(fit(part, (width, height)), (left, top))

    if phone and draft:
        strip((50, 1002, 730, 1084), 12, 620)
        strip((50, 1100, 730, 1270), 132, 620)
    elif draft:
        strip((50, 780, 726, 848), 20, 1064)
        strip((50, 866, 726, 956), 154, 1064)
    elif phone:
        strip((42, 156, 738, 328), 0, 506)
        strip((42, 532, 738, 700), 126, 568)
        strip((18, 1332, 656, 1420), 260, 576)
    else:
        strip((28, 168, 748, 316), 0, 634)
        strip((28, 418, 748, 512), 132, 870)
        strip((18, 1074, 576, 1154), 252, 628)
    return card


def scene(name, index, crop, original):
    im = Image.open(raw / name / f"{index}.png").convert("RGB")
    if name.startswith("voice"):
        return voice(im, name.endswith("phone"), index == 40, crop[2:])
    if name == "week-wide":
        im = fit(im, original.size)
    elif name.endswith("wide"):
        im = im.crop((128, 0, 1960, 1240))
        im.paste(original.crop((0, 40, 52, 88)).convert("RGB"), (0, 40))
    else:
        status = (0, 0, 780, 90)
        bar = original.crop(status).convert("RGB")
        if name == "calendar-phone":
            bar.paste("white", (0, 0, 270, 90))
            font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 34)
            ImageDraw.Draw(bar).text((142, 76), "13:15", fill="black", font=font, anchor="ms")
        im.paste(ImageChops.multiply(bar, im.crop(status)))
    return im


def encode(path, frames, size, quality):
    command = [
        "ffmpeg", "-loglevel", "error", "-y", "-f", "rawvideo", "-s", "%dx%d" % size,
        "-pix_fmt", "rgb24", "-framerate", "20", "-i", "-", "-an", "-c:v", "libx264",
        "-threads", "3", "-preset", "slow", "-crf", str(quality), "-pix_fmt", "yuv420p",
        "-colorspace", "smpte170m", "-color_range", "tv", "-movflags", "+faststart",
        *(["-sc_threshold", "0", "-refs", "4"] if path.stem == "calendar-phone" else []), path,
    ]
    with subprocess.Popen(command, stdin=subprocess.PIPE) as proc:
        for index in range(80):
            if index in frames:
                pixels = frames[index]()
            proc.stdin.write(pixels)
        proc.stdin.close()
        assert proc.wait() == 0
    info = json.loads(subprocess.check_output([
        "ffprobe", "-loglevel", "error", "-show_streams", "-of", "json", path,
    ]))
    stream, = info["streams"]
    assert stream["codec_name"] == "h264" and stream["pix_fmt"] == "yuv420p"
    assert [stream["width"], stream["height"]] == list(size)
    assert stream["nb_frames"] == "80" and float(stream["duration"]) == 4
    assert stream["avg_frame_rate"] == "20/1"
    data = path.read_bytes()
    assert data.index(b"moov") < data.index(b"mdat")


def decode(path, size):
    with subprocess.Popen([
        "ffmpeg", "-loglevel", "error", "-threads", "2", "-i", path,
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-",
    ], stdout=subprocess.PIPE) as proc:
        length = size[0] * size[1] * 3
        for _ in range(80):
            yield Image.frombytes("RGB", size, proc.stdout.read(length))
        assert not proc.stdout.read() and proc.wait() == 0


def diff(a, b):
    delta = np.asarray(ImageChops.difference(a.convert("RGB"), b.convert("RGB")))
    different = int(np.any(delta, axis=2).sum())
    return dict(changedPixels=different, totalPixels=delta.shape[0] * delta.shape[1],
                maxChannel=int(delta.max()), meanAbsoluteChannel=round(float(delta.mean()), 4))


def placement(asset, crop, backing, last):
    still = "still-" + Path(asset).stem + ".png"
    reference = Image.open(assets / asset).convert("RGBA")
    backing = backing.convert("RGBA")
    assert reference.size == backing.size
    backing.putalpha(reference.getchannel("A"))
    patch = fit(last, crop[2:])
    backing.paste(patch, crop[:2])
    backing.save(films / still)
    fit_diff = diff(Image.open(films / still).crop(box(crop)), patch)
    assert fit_diff["changedPixels"] == 0
    return dict(picture=asset, pictureSize=reference.size, crop=crop, still=still,
                originalDiff=diff(reference.crop(box(crop)), patch), stillDiff=fit_diff)


def phone_day(last):
    day = Image.open(assets / day_file).convert("RGBA")
    screen = fit(last, (552, round(last.height * 552 / last.width)))
    top = day.crop((112, 42, 664, 118)).convert("RGB")
    top.paste("white", (54, 32, 151, 58))
    top.paste("white", (385, 32, 516, 58))
    day.paste(ImageChops.multiply(top, screen.crop((0, 0, 552, 76))), (112, 42))
    area = (0, 76, 552, 1058)
    result = placement(day_file, day_crop, day, screen.crop(area))
    result.update(scaledFrame=screen.size, sourceCrop=[0, 76, 552, 982], staticOnly=True)
    return result


def budget(name):
    return (180 if name == "calendar-phone" else 120 if name.endswith("phone") else 240) * 1024


def build(name, asset, crop, quality, samples):
    original = Image.open(assets / asset).convert("RGBA")
    path = films / (name + ".mp4")
    indices = sorted(int(p.stem) for p in (raw / name).glob("*.png"))
    backing = scene(name, indices[-1], crop, original)
    if name.startswith("voice"):
        backing = original.copy()
        backing.paste("white", box(crop))

    def pixels(index):
        im = scene(name, index, crop, original)
        if im.size == original.size:
            im = im.crop(box(crop))
        assert im.size == crop[2:]
        return im.tobytes()

    frames = {i: lambda i=i: pixels(i) for i in indices}
    encode(path, frames, crop[2:], quality)
    limit = budget(name)
    print(name, path.stat().st_size, "of", limit, flush=True)
    thumbs = []
    for i, im in enumerate(decode(path, crop[2:])):
        if i == 0 or i == 79:
            im.save(films / (name + ("-first.png" if i == 0 else "-last.png")))
        if i in samples:
            preview = backing.convert("RGBA")
            preview.putalpha(original.getchannel("A"))
            preview.paste(im, crop[:2])
            max_width = 390 if name.endswith("phone") else 916 if name == "calendar-wide" else 1080
            preview.thumbnail((max_width, 844), Image.Resampling.LANCZOS)
            thumbs.append(preview)
    placements = [placement(asset, crop, backing, im)]
    if name == "calendar-phone":
        placements.append(phone_day(im))
    w, h = thumbs[0].size
    cols = 4 if len(thumbs) == 8 else 2 if len(thumbs) % 2 == 0 else 1 if w > h else 3
    sheet = Image.new("RGB", ((w + 10) * cols + 10, (h + 10) * (len(thumbs) // cols) + 10), "#ddd9d5")
    for index, thumb in enumerate(thumbs):
        sheet.paste(thumb, (10 + (index % cols) * (w + 10), 10 + (index // cols) * (h + 10)), thumb)
    sheet.save(sheets / (name + ".png"))
    print(placements[0]["originalDiff"], flush=True)
    return dict(file=path.name, bytes=path.stat().st_size, durationMs=4000, fps=20, frames=80,
                first=name + "-first.png", last=name + "-last.png", placements=placements)


results = []
for name in sys.argv[3:] or specs:
    results.append(build(name, *specs[name]))
if not sys.argv[3:]:
    assert all(item["bytes"] <= budget(Path(item["file"]).stem) for item in results)
    for variant, limit in (("phone", 240), ("wide", 480)):
        assert sum((films / f"{tab}-{variant}.mp4").stat().st_size
                   for tab in ("todos", "calendar")) <= limit * 1024
    manifest = dict(release="v1.43.1", codec="H.264", audio=False,
                    coordinates="x, y, width, height in original picture pixels; use still instead of picture",
                    comparison="Last decoded RGB against the picture crop, 0–255; for staticOnly scale with Lanczos then take sourceCrop, no video overlay",
                    films=results)
    (films / "films.json").write_text(json.dumps(manifest, indent=2) + "\n")
