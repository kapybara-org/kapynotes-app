#!/usr/bin/env python3
"""Store boards for 1.37.0 (KAPY-301): puts a device capture under its eyebrow
and headline, as the approved Paper boards in packaging/store-assets draw
them: a #0D0D0D ground, a Geist eyebrow in #E8772D, a Shantell Sans headline,
and the capture in a thin rounded frame with a faint warm glow, cut off at
the bottom on a phone and whole on a tablet.

  tool/store_board.py <board>...      e.g. play-phone-01, play-feature
  tool/store_board.py --list

reads build/screenshots/<capture>-device.png (an iPhone's, iPad's or Mac's
under build/screenshots/apple/<set>/, Windows' under build/screenshots/windows/)
and writes
build/store-assets/<folder>/<nn>.png, an opaque sRGB PNG at the slot's size.
"""
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
FONTS = ROOT / "assets" / "fonts"
GROUND = (13, 13, 13)
QUIET = (163, 163, 163)
ORANGE = (232, 119, 45)
WHITE = (255, 255, 255)
BORDER = (57, 50, 45)

# What each board says and shows: (eyebrow, headline, capture, with Pro).
SHOTS = {
    "calendar": ("Calendar", "Notes, to-dos and your calendar, in one app", "phone-calendar", False),
    "meeting": ("Meeting notes", "A note for every meeting, in one tap", "phone-meeting-note", False),
    "tasks": ("Tasks", "Every to-do, from every note", "phone-tasks", False),
    "daily": ("Daily notes", "A page for every day", "phone-notes", False),
    "notebooks": ("Notebooks", "A notebook for every project", "phone-notebooks", False),
    "kapy-ai": ("Kapy AI", "Ready for every meeting", "phone-kapy-ai", False),
    "voice": ("Voice notes", "Say it, and it's written down", "phone-voice", False),
    "calculator": ("Live calculator", "Lines that add up as you type", "phone-calculator", False),
    "recaps": ("Monthly and yearly recaps", "Look back on your month and your year",
               ("phone-recap-month", "phone-recap-year"), True),
}
# Calendar, notes and to-dos first, as the store's first three pictures are
# all that search shows, then the notes by day and by notebook. Google Play
# takes 8 phone pictures, Apple 10, and each set ends on the sign-off.
PLAY_PHONE = ["calendar", "meeting", "tasks", "daily", "notebooks", "kapy-ai", "voice"]
IPHONE = ["calendar", "meeting", "tasks", "daily", "notebooks", "kapy-ai", "voice", "calculator", "recaps"]
TABLET = {
    "01": ("Calendar", "Notes, to-dos and your calendar, in one app", "tab10-calendar", False),
    "02": ("Meeting notes", "Your day beside your writing", "tab10-meeting-note", False),
    "03": ("Tasks", "Every to-do, from every note", "tab10-tasks", False),
    "04": ("Notebooks", "A notebook for every project", "tab10-notebooks", False),
    "05": ("Kapy AI", "Ready for every meeting", "tab10-kapy-ai", False),
}
# The 7" has no calendar panel and no Tasks board: its shot 2 is its notes
# beside the meeting note.
TAB7 = {
    "01": ("Calendar", "Notes, to-dos and your calendar, in one app", "tab7-calendar", False),
    "02": ("Daily notes", "A page for every day", "tab7-meeting-note", False),
    "03": ("Notebooks", "A notebook for every project", "tab7-notebooks", False),
    "04": ("Kapy AI", "Ready for every meeting", "tab7-kapy-ai", False),
}

# Captures whose point reaches the foot of the screen (a chat, the notebooks
# sidebar down to New notebook), shown as the whole phone, smaller, instead
# of cut off at the bottom.
WHOLE = {"phone-notebooks", "phone-kapy-ai"}

# iPad boards whose frame starts higher than the rest, so the foot doesn't
# cut through a button: Kapy AI's answer, one line longer since 1.39.2, ends
# on Open note.
IPAD_TOP = {"ios-ipad-05": 511}

BOARDS = {}
for i, name in enumerate(PLAY_PHONE, 1):
    BOARDS[f"play-phone-{i:02d}"] = ("play-store/phone", f"{i:02d}", "phone", (1080, 1920), SHOTS[name])
for i, name in enumerate(IPHONE, 1):
    BOARDS[f"ios-iphone-{i:02d}"] = ("app-store/iphone-6.9", f"{i:02d}", "iphone", (1320, 2868), SHOTS[name])
# The iPad's own five: Tasks third, Notebooks fourth. On its side, as the
# tablets' are, so the panels sit beside the note.
for n, (eyebrow, headline, capture, pro) in TABLET.items():
    BOARDS[f"ios-ipad-{n}"] = ("app-store/ipad-13", n, "ipad", (2752, 2064),
                               (eyebrow, headline, capture, pro))
for n, spec in TABLET.items():
    BOARDS[f"play-tab10-{n}"] = ("play-store/tablet-10", n, "tablet", (1920, 1080), spec)
for n, spec in TAB7.items():
    BOARDS[f"play-tab7-{n}"] = ("play-store/tablet-7", n, "tablet", (1920, 1080), spec)

def font(name, size, weight):
    f = ImageFont.truetype(str(FONTS / name), size)
    f.set_variation_by_axes([weight])
    return f


def wrap(draw, text, f, width):
    lines, line = [], ""
    for word in text.split():
        trial = f"{line} {word}".strip()
        if line and draw.textlength(trial, font=f) > width:
            lines.append(line)
            line = word
        else:
            line = trial
    return lines + [line]


def balanced(draw, text, f, width, count):
    """[text] in [count] lines whose longest is as short as it can be, or
    None when they can't all fit in [width]."""
    words = text.split()
    best = None
    def splits(start, left):
        if left == 1:
            yield [" ".join(words[start:])]
            return
        for end in range(start + 1, len(words) - left + 2):
            for rest in splits(end, left - 1):
                yield [" ".join(words[start:end])] + rest
    for lines in splits(0, count):
        longest = max(draw.textlength(line, font=f) for line in lines)
        if longest <= width and (best is None or longest < best[0]):
            best = (longest, lines)
    return best and best[1]


def headline_lines(draw, text, size, width, weight=520, smallest=0.86):
    """The headline at [size] in as few lines as fit, down to [smallest] of
    [size] to keep it to two lines, as the Paper boards' headlines are."""
    for count in (1, 2):
        step = size
        while step >= round(size * smallest):
            f = font("ShantellSans-Variable.ttf", step, weight)
            lines = balanced(draw, text, f, width, count)
            if lines and (count == 2 or step == size):
                return f, step, lines
            step -= 2
    f = font("ShantellSans-Variable.ttf", size, weight)
    return f, size, balanced(draw, text, f, width, 3) or wrap(draw, text, f, width)


def rounded_mask(size, radius):
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius, fill=255)
    return mask


def edges_clear(image, label):
    """Stops when a run of pure black, or of clear pixels, lies along any
    edge of [image]: what a capture reads where its window reached past
    every screen, or where nothing was painted. A window's rounded corners
    are clear, so a clear run that starts at a corner may reach 64 px."""
    rgba = image.convert("RGBA")
    w, h = rgba.size
    px = rgba.load()
    edges = {"top": [[(x, y) for x in range(w)] for y in (0, 1)],
             "bottom": [[(x, y) for x in range(w)] for y in (h - 2, h - 1)],
             "left": [[(x, y) for y in range(h)] for x in (0, 1)],
             "right": [[(x, y) for y in range(h)] for x in (w - 2, w - 1)]}
    for edge, lines in edges.items():
        for points in lines:
            for kind, hit in (("pure black", lambda p: p[3] and p[:3] == (0, 0, 0)),
                              ("clear", lambda p: p[3] == 0)):
                runs, start = [], None
                for i, point in enumerate(points + [None]):
                    if point is not None and hit(px[point]):
                        start = i if start is None else start
                    elif start is not None:
                        runs.append((start, i))
                        start = None
                for a, b in runs:
                    corner = kind == "clear" and (a == 0 or b == len(points))
                    if b - a >= (65 if corner else 8):
                        raise SystemExit(f"{label}: {kind} along its {edge} edge, "
                                         f"{b - a} px from {points[a]}")


def framed(board, capture, box, radius, glow):
    """[capture] scaled to the frame's inside width, in a frame at [box]
    (left, top, right, bottom; bottom past the board cuts it off)."""
    edges_clear(capture, "a capture")
    left, top, right, bottom = box
    halo = Image.new("RGB", board.size, (0, 0, 0))
    ImageDraw.Draw(halo).rounded_rectangle(box, radius, fill=(32, 18, 7))
    halo = halo.filter(ImageFilter.GaussianBlur(glow))
    board.paste(ImageChops.add(board, halo))
    inner = (right - left - 4, bottom - top - 4)
    scale = inner[0] / capture.width
    shot = capture.resize((inner[0], round(capture.height * scale)), Image.LANCZOS)
    shot = shot.crop((0, 0, inner[0], min(inner[1], shot.height)))
    face = Image.new("RGB", inner, GROUND)
    face.paste(shot, (0, 0))
    board.paste(face, (left + 2, top + 2), rounded_mask(inner, radius - 2))
    ImageDraw.Draw(board).rounded_rectangle(box, radius, outline=BORDER, width=2)


def shots_for(folder):
    """Where a board's captures are: the Android emulators' in
    build/screenshots, the iPhone's and the iPad's, which share their names,
    as the Apple run's artifact unpacks them, in build/screenshots/apple/."""
    root = ROOT / "build" / "screenshots"
    return {"app-store/iphone-6.9": root / "apple" / "iphone",
            "app-store/ipad-13": root / "apple" / "ipad"}.get(folder, root)


def compose(key):
    folder, number, layout, size, (eyebrow, headline, capture, pro) = BOARDS[key]
    def read(name):
        return Image.open(shots_for(folder) / f"{name}-device.png").convert("RGB")

    shots = [read(name) for name in (capture if isinstance(capture, tuple) else (capture,))]
    shot = shots[0]
    board = Image.new("RGB", size, GROUND)
    draw = ImageDraw.Draw(board)
    if layout in ("phone", "iphone", "ipad"):
        # The Play phone's board, made at 1080 wide, scaled to the slot's
        # width; the iPad's text is smaller than that scale, as the approved
        # iPad boards have it, and its frame wider.
        k = size[0] / 1080
        t = 1.45 if layout == "ipad" else k
        def at(value, scale=k):
            return round(value * scale)
        brow = font("Geist-Variable.ttf", at(35, t), 500)
        # The iPad on its side has the room for each headline on one line.
        wrap = at(920, k) if layout != "ipad" else at(1700 if size[0] > size[1] else 920, t)
        head, px, lines = headline_lines(draw, headline, at(84, t), wrap)
        draw.text((size[0] / 2, at(103, t)), eyebrow, font=brow, fill=ORANGE, anchor="mt")
        y = at(167, t)
        for line in lines:
            draw.text((size[0] / 2, y), line, font=head, fill=WHITE, anchor="mt")
            y += round(px * 98 / 84)
        if pro:
            draw.text((size[0] / 2, y + at(13, t)), "With Pro", font=font("Geist-Variable.ttf", at(28, t), 400),
                      fill=QUIET, anchor="mt")
            y += at(57, t)
        top = max(at(420, t), y + at(68 - 98 + 87, t))
        if layout == "iphone":
            # Every iPhone board's frame starts here, low enough that the
            # voice note's starters, which name other apps, fall under the cut.
            top = max(top, 610)
        if len(shots) == 2:
            # Two phones side by side, the second lower, each whole.
            for (left, drop), image in zip(((27, 0), (551, 120)), shots):
                width = at(501)
                height = round(image.height * (width - 4) / image.width) + 4
                framed(board, image, (at(left), top + at(drop), at(left) + width, top + at(drop) + height),
                       at(48), at(45))
        elif layout == "ipad":
            top = IPAD_TOP.get(key, top)
            margin = round(size[0] * (0.06 if size[0] > size[1] else 0.102))
            framed(board, shot, (margin, top, size[0] - margin, size[1] + 400), 44, at(45, t))
        elif capture in WHOLE:
            bottom = size[1] - at(60)
            width = round((bottom - top - 4) * shot.width / shot.height) + 4
            left = (size[0] - width) // 2
            framed(board, shot, (left, top, left + width, bottom), at(56), at(45))
        elif layout == "iphone":
            # The iPhone's board is taller for its width than Play's, so its
            # frame is wider, to be cut at the foot as much: the voice
            # note's starters, which name other apps, fall under the cut.
            margin = at(40)
            framed(board, shot, (margin, top, size[0] - margin, size[1] + 400), at(64), at(45))
        else:
            # Low enough that the cut falls above the Ask Kapy bar, which
            # would otherwise be cut in half at the board's foot.
            top = max(top, 505)
            framed(board, shot, (at(148), top, at(931), size[1] + 200), at(64), at(45))
    else:
        brow = font("Geist-Variable.ttf", 31, 500)
        head, px, lines = headline_lines(draw, headline, 66, 620)
        pitch = round(px * 80 / 66)
        block = 58 + pitch * len(lines) + (40 if pro else 0)
        y = 540 - block // 2 - 10
        draw.text((99, y), eyebrow, font=brow, fill=ORANGE, anchor="lt")
        y += 58
        for line in lines:
            draw.text((98, y), line, font=head, fill=WHITE, anchor="lt")
            y += pitch
        if pro:
            draw.text((99, y + 4), "With Pro", font=font("Geist-Variable.ttf", 26, 400),
                      fill=QUIET, anchor="lt")
        framed(board, shot, (778, 198, 1869, 881), 32, 45)
    out = ROOT / "build" / "store-assets" / folder / f"{number}.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    board.save(out, optimize=True)
    print(out.relative_to(ROOT))


# The sign-off, last on each phone set: the phone's Calendar day in front of
# a computer's Calendar page in light, the price line under the headline.
SIGNOFF = {
    f"play-phone-{len(PLAY_PHONE) + 1:02d}": ("play-store/phone", f"{len(PLAY_PHONE) + 1:02d}", (1080, 1920),
                      "iPhone, iPad, Mac, Windows, Linux and Android", "phone-calendar", "windows-calendar"),
    f"ios-iphone-{len(IPHONE) + 1:02d}": ("app-store/iphone-6.9", f"{len(IPHONE) + 1:02d}", (1320, 2868),
                      "iPhone, iPad, Mac, Windows and Linux", "phone-calendar", "mac-calendar"),
}
SIGNOFF_HEADLINE = "Your whole day, in one app"
SIGNOFF_LINE = "Free for 20 notes, or pay once for Pro"


def signoff(key):
    folder, number, size, eyebrow, phone, computer = SIGNOFF[key]
    shots = shots_for(folder)
    desk = ROOT / "build" / "screenshots" / ("apple/mac" if computer == "mac-calendar" else "windows")
    k = size[0] / 1080
    def at(value):
        return round(value * k)
    board = Image.new("RGB", size, GROUND)
    draw = ImageDraw.Draw(board)
    brow = font("Geist-Variable.ttf", at(35), 500)
    head, px, lines = headline_lines(draw, SIGNOFF_HEADLINE, at(84), at(920))
    draw.text((size[0] / 2, at(103)), eyebrow, font=brow, fill=ORANGE, anchor="mt")
    y = at(167)
    for line in lines:
        draw.text((size[0] / 2, y), line, font=head, fill=WHITE, anchor="mt")
        y += round(px * 98 / 84)
    draw.text((size[0] / 2, y + at(13)), SIGNOFF_LINE, font=font("Geist-Variable.ttf", at(30), 400),
              fill=QUIET, anchor="mt")
    top = y + at(110)
    window = Image.open(desk / f"{computer}-device.png").convert("RGBA")
    if computer == "windows-calendar":
        # Less the window's 2 px border at 150%, which the board's frame
        # draws instead.
        window = window.crop((2, 2, window.width - 2, window.height - 2))
    edges_clear(window, f"{computer}-device.png")
    # The window's own rounded corners are clear: on the board's ground.
    ground = Image.new("RGBA", window.size, (*GROUND, 255))
    window = Image.alpha_composite(ground, window).convert("RGB")
    hand = Image.open(shots / f"{phone}-device.png").convert("RGB")
    width = at(1000)
    height = round(window.height * (width - 4) / window.width) + 4
    left = (size[0] - width) // 2
    # The phone from under the window's middle, no wider than half the
    # board, and the two together in the middle of the room under the words.
    drop = round(height * 0.42)
    pw = min(at(540), round((size[1] - at(60) - top - drop - 4) * hand.width / hand.height) + 4)
    ph = round(hand.height * (pw - 4) / hand.width) + 4
    top += max(0, (size[1] - at(60) - top - drop - ph) // 2)
    framed(board, window, (left, top, left + width, top + height), at(18), at(45))
    pleft = size[0] - at(60) - pw
    framed(board, hand, (pleft, top + drop, pleft + pw, top + drop + ph), at(48), at(45))
    out = ROOT / "build" / "store-assets" / folder / f"{number}.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    board.save(out, optimize=True)
    print(out.relative_to(ROOT))


FEATURE = ("Notes, to-dos and your calendar, in one app",
           "A page for every day, with your calendar, to-dos and voice notes.",
           "phone-calendar")
SOFT = (237, 237, 237)


def feature():
    """Play's feature graphic, 1024 x 500 with no alpha, laid out as the
    approved one: the icon and name, the headline and a line under it in the
    left half, and the phone on the right, cut off at the bottom."""
    headline, line, capture = FEATURE
    board = Image.new("RGB", (1024, 500), GROUND)
    draw = ImageDraw.Draw(board)
    icon = Image.open(ROOT / "packaging" / "store-assets" / "play-store" / "icon-512.png").convert("RGB")
    board.paste(icon.resize((64, 64), Image.LANCZOS), (64, 72), rounded_mask((64, 64), 14))
    draw.text((145, 104), "Kapy Notes", font=font("Geist-Variable.ttf", 31, 500), fill=SOFT, anchor="lm")
    width = 520
    size = 52
    head = font("ShantellSans-Variable.ttf", size, 520)
    lines = balanced(draw, headline, head, width, 3)
    y = 168
    for text in lines:
        draw.text((64, y), text, font=head, fill=SOFT, anchor="lt")
        y += 62
    small = font("Geist-Variable.ttf", 20, 400)
    y += 14
    for text in balanced(draw, line, small, width, 2) or wrap(draw, line, small, width):
        draw.text((65, y), text, font=small, fill=QUIET, anchor="lt")
        y += 30
    shot = Image.open(ROOT / "build" / "screenshots" / f"{capture}-device.png").convert("RGB")
    framed(board, shot, (658, 54, 961, 700), 38, 40)
    out = ROOT / "build" / "store-assets" / "play-store" / "feature-graphic.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    board.save(out, optimize=True)
    print(out.relative_to(ROOT))


# The Microsoft Store's nine: the Windows window itself, 1920 x 1080, in the
# order handoffs/microsoft-store/listing.md uploads them.
MS_STORE = ["1-calendar", "2-meeting-note", "3-notes", "4-tasks", "5-voice",
            "6-kapy-ai", "7-notebooks", "8-notes-dark", "9-ai-apps"]


def ms_store(key):
    """The 1920 x 1080 screen at 150%, as the driver read it with the window
    over all of it, its border just past the screen's edges."""
    name = key.removeprefix("ms-store-")
    window = Image.open(ROOT / "build" / "screenshots" / "windows" / f"windows-store-{name}-device.png")
    if window.size != (1920, 1080):
        raise SystemExit(f"{key}: the screen is {window.width} x {window.height}, not 1920 x 1080")
    window = window.convert("RGB")
    edges_clear(window, key)
    out = ROOT / "build" / "store-assets" / "microsoft-store" / f"{name}.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    window.save(out, optimize=True)
    print(out.relative_to(ROOT))


def main(args):
    if not args or args == ["--list"]:
        print("\n".join(sorted([*BOARDS, *SIGNOFF, "play-feature",
                                 *(f"ms-store-{name}" for name in MS_STORE)])))
        return
    for key in args:
        if key == "play-feature":
            feature()
        elif key.startswith("ms-store-"):
            ms_store(key)
        elif key in SIGNOFF:
            signoff(key)
        else:
            compose(key)


if __name__ == "__main__":
    main(sys.argv[1:])
