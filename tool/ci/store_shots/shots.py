"""Takes the Microsoft Store listing's screenshots from the installed Store
package of Kapy Notes on a Windows runner: for each shot it writes the sample
library (library.py) into the app's real AppData, starts the package, sets its
window to exactly 1920 x 1080 on the 150% display windows_mixed_scale.ps1 makes,
plays a few clicks and keys, and saves the window as the screen shows it.
Nothing is drawn on or retouched; each step also leaves a debug still.

    python tool/ci/store_shots/shots.py --aumid <PackageFamilyName>!KapyNotes --out build/store-shots

Positions are logical pixels in the window's client area, measured on a
1277 x 689 window (1916 x 1033 at 150%); a negative x or y counts from the right or bottom edge.
"""

import argparse
import ctypes
import ctypes.wintypes as wt
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

from PIL import ImageGrab

import library

if os.environ.get("CI") != "true":
    sys.exit("shots.py is for CI runners: it replaces the app's data.")

user32 = ctypes.WinDLL("user32", use_last_error=True)
dwmapi = ctypes.WinDLL("dwmapi")
kernel32 = ctypes.WinDLL("kernel32")
user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))  # per monitor v2

SIZE = (1920, 1080)
DATA = Path(os.environ["APPDATA"]) / "com.kapybara" / "Kapy Notes"
LOCAL = Path(os.environ["LOCALAPPDATA"]) / "com.kapybara" / "Kapy Notes"

RAIL = (38, 400)  # the rail's empty middle: takes the caret out of the note

# The notes list open with its pinned notes, and Settings' spell check off,
# so place names carry no red underline.
DESK = {"sidebarVisible.v2": True, "pinnedShown.v1": True, "spellCheck.v1": False}
SHOTS = [
    # Today's notes and the pinned ones beside the trip note, its budget adding up.
    ("1-notes-light", "light", "trip", DESK, [("click", *RAIL)]),
    ("1-notes-dark", "dark", "trip", DESK, [("click", *RAIL)]),
    # Tasks from every note: one picked as Do now, the rest with their notes.
    ("2-tasks-light", "light", "trip", DESK, [
        ("key", "alt+2"), ("wait", 1.5),
        ("click", 805, 262), ("wait", 1.5),  # Pick on the first of the pair
        ("click", 566, 311), ("wait", 1.2),  # Stop choosing
    ]),
    # The voice note's recording, opened on its summary.
    ("3-voice-light", "light", "voice", DESK, [
        ("click", *RAIL), ("click", 608, 274), ("wait", 2.0),
    ]),
    # Kapy AI's answer about the trip, opened from its chats.
    ("4-kapy-ai-light", "light", "trip", DESK, [
        ("click", *RAIL), ("key", "ctrl+j"), ("wait", 1.2),
        ("click", -85, 26), ("wait", 1.0),    # Chats
        ("click", -245, 142), ("wait", 1.5),  # the one chat
    ]),
    # Settings, Connected apps, with Claude Code and Codex connected: each
    # given its setup by the app, then used once with it (an MCP initialize on
    # 127.0.0.1, the call the app itself would get from either).
    ("5-ai-apps-light", "light", "trip", {**DESK, "mcp.v1": {"enabled": True}}, [
        ("click", 37, -76), ("wait", 1.2),    # Settings, above the account button
        ("click", 262, 359), ("wait", 1.2),   # Connected apps, below the account row
        ("click", 364, -66), ("wait", 0.6),   # put away the test build's What's new card
        ("click", 1025, 224), ("wait", 1.5),  # Claude Code's Copy setup
        ("connect", "claude mcp add"),
        ("click", 235, 181), ("wait", 0.8), ("click", 262, 359), ("wait", 1.0),
        ("click", 1025, 341), ("wait", 1.5),  # Codex's, below Claude Desktop
        ("connect", "[mcp_servers.kapy-notes]"),
        ("click", 235, 181), ("wait", 0.8), ("click", 262, 359), ("wait", 1.0),
    ]),
    # The folders, the trip's open, beside the pinned budget.
    ("6-folders-light", "light", "budget",
     {**DESK, "foldersShown.v1": True, "openFolders.v1": [library.note_id("folder/travel")]},
     [("click", *RAIL)]),
]


# KAP-931: the title bar wears the app's light or dark whatever Windows is set
# to, from the first frame, after Windows' own colour-change message, and as
# Windows turns while the app is on Auto. ("expect", brightness, label)
# checks the title bar and keeps the window as <name>-<label>.png.
TITLE_BAR = [
    ("tb-dark-app-light-windows", "dark", "trip", DESK, [
        ("click", *RAIL), ("expect", "dark", "settled"),
        ("colour",), ("wait", 1.5), ("expect", "dark", "after-colour-message"),
    ], "light"),
    ("tb-light-app-dark-windows", "light", "trip", DESK, [
        ("click", *RAIL), ("expect", "light", "settled"),
        ("colour",), ("wait", 1.5), ("expect", "light", "after-colour-message"),
    ], "dark"),
    ("tb-auto", "system", "trip", DESK, [
        ("click", *RAIL), ("expect", "light", "windows-light"),
        ("windows", "dark"), ("wait", 2.5), ("expect", "dark", "windows-turned-dark"),
        ("windows", "light"), ("wait", 2.5), ("expect", "light", "windows-turned-light"),
    ], "light"),
]

class RECT(ctypes.Structure):
    _fields_ = [("left", ctypes.c_long), ("top", ctypes.c_long),
                ("right", ctypes.c_long), ("bottom", ctypes.c_long)]


def frame(hwnd):
    """The window as the screen shows it, without its invisible borders."""
    r = RECT()
    dwmapi.DwmGetWindowAttribute(hwnd, 9, ctypes.byref(r), ctypes.sizeof(r))
    return r.left, r.top, r.right, r.bottom


def window_rect(hwnd):
    r = RECT()
    user32.GetWindowRect(hwnd, ctypes.byref(r))
    return r.left, r.top, r.right, r.bottom


def client(hwnd):
    r = RECT()
    user32.GetClientRect(hwnd, ctypes.byref(r))
    origin = wt.POINT(0, 0)
    user32.ClientToScreen(hwnd, ctypes.byref(origin))
    return origin.x, origin.y, r.right, r.bottom


def find_window():
    found = []
    proc = ctypes.WINFUNCTYPE(ctypes.c_bool, wt.HWND, wt.LPARAM)

    def each(hwnd, _):
        name = ctypes.create_unicode_buffer(64)
        user32.GetClassNameW(hwnd, name, 64)
        if name.value == "FLUTTER_RUNNER_WIN32_WINDOW" and user32.IsWindowVisible(hwnd):
            found.append(hwnd)
        return True

    user32.EnumWindows(proc(each), 0)
    return found[0] if found else None


def stop_app():
    subprocess.run(["taskkill", "/F", "/IM", "kapy_notes.exe"], capture_output=True)
    for _ in range(60):
        if b"kapy_notes.exe" not in subprocess.run(["tasklist"], capture_output=True).stdout:
            return
        time.sleep(0.25)


def foreground(hwnd):
    # Windows hands the foreground only to the process with the last input,
    # so a tap of Alt makes it this one first.
    user32.keybd_event(0x12, 0, 0, 0)
    user32.keybd_event(0x12, 0, 2, 0)
    user32.ShowWindow(hwnd, 9)  # SW_RESTORE
    user32.SetForegroundWindow(hwnd)


def place(hwnd):
    """Sizes the window so the screen's 1920 x 1080 holds exactly its title bar
    and content: its thin translucent border, through which the desktop shows,
    falls just past the screen's edges."""
    for _ in range(10):
        f, w = frame(hwnd), window_rect(hwnd)
        cx, cy, cw, ch = client(hwnd)
        if f[1] < 0 and cx == 0 and cx + cw == SIZE[0] and cy + ch == SIZE[1]:
            return
        # The border is the frame outside the client on the left; the title
        # bar sits inside the same border at the top.
        border = cx - f[0]
        target = (-border, -border, SIZE[0] + border, SIZE[1] + (f[3] - (cy + ch)))
        left, top = w[0] - f[0], w[1] - f[1]
        right, bottom = w[2] - f[2], w[3] - f[3]
        user32.SetWindowPos(hwnd, 0, target[0] + left, target[1] + top,
                            target[2] - target[0] + right - left,
                            target[3] - target[1] + bottom - top, 0x0040)
        time.sleep(0.8)
    raise RuntimeError(f"the window would not fill the screen: frame {frame(hwnd)}, client {client(hwnd)}")


def placed(hwnd):
    cx, cy, cw, ch = client(hwnd)
    return frame(hwnd)[1] < 0 and cx == 0 and cx + cw == SIZE[0] and cy + ch == SIZE[1]


def point(hwnd, x, y):
    cx, cy, cw, ch = client(hwnd)
    scale = user32.GetDpiForWindow(hwnd) / 96
    lw, lh = cw / scale, ch / scale
    lx = lw + x if x < 0 else x
    ly = lh + y if y < 0 else y
    return round(cx + lx * scale), round(cy + ly * scale)


def click(hwnd, x, y):
    sx, sy = point(hwnd, x, y)
    user32.SetCursorPos(sx, sy)
    time.sleep(0.15)
    user32.mouse_event(0x2, 0, 0, 0, 0)
    time.sleep(0.05)
    user32.mouse_event(0x4, 0, 0, 0, 0)
    time.sleep(0.3)
    rest(hwnd)


def rest(hwnd):
    """The pointer over the rail's empty middle, where nothing reacts to it."""
    user32.SetCursorPos(*point(hwnd, *RAIL))


VK = {"ctrl": 0x11, "alt": 0x12, "shift": 0x10, "esc": 0x1B}


def key(combo):
    names = combo.split("+")
    codes = [VK.get(n) or ord(n.upper()) for n in names]
    for c in codes:
        user32.keybd_event(c, 0, 0, 0)
        time.sleep(0.03)
    for c in reversed(codes):
        user32.keybd_event(c, 0, 2, 0)
        time.sleep(0.03)
    time.sleep(0.2)


def clipboard():
    user32.OpenClipboard.argtypes = [wt.HWND]
    user32.GetClipboardData.restype = ctypes.c_void_p
    kernel32.GlobalLock.restype = ctypes.c_void_p
    kernel32.GlobalLock.argtypes = [ctypes.c_void_p]
    kernel32.GlobalUnlock.argtypes = [ctypes.c_void_p]
    for _ in range(20):
        if user32.OpenClipboard(None):
            break
        time.sleep(0.1)
    try:
        handle = user32.GetClipboardData(13)  # CF_UNICODETEXT
        if not handle:
            return ""
        text = ctypes.wstring_at(kernel32.GlobalLock(handle))
        kernel32.GlobalUnlock(handle)
        return text
    finally:
        user32.CloseClipboard()


def connect(expected):
    """Uses the setup the app just copied once, as the app it was for would."""
    text = clipboard()
    if expected not in text:
        raise RuntimeError(f"the clipboard holds no {expected!r} setup")
    url = re.search(r"http://127\.0\.0\.1:\d+/mcp", text).group(0)
    token = re.search(r"Bearer ([A-Za-z0-9_\-]+)", text).group(1)
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
        "protocolVersion": "2025-06-18", "capabilities": {},
        "clientInfo": {"name": "store-shots", "version": "1"}}}).encode()
    request = urllib.request.Request(url, body, {
        "Authorization": f"Bearer {token}", "Content-Type": "application/json",
        "Accept": "application/json, text/event-stream"})
    with urllib.request.urlopen(request, timeout=10) as response:
        print(f"    {expected}: initialize -> {response.status}")


def grab(path):
    image = ImageGrab.grab(bbox=(0, 0, *SIZE), all_screens=True)
    image.save(path, optimize=True)
    return image


def hide_taskbar():
    for name in ("Shell_TrayWnd", "Shell_SecondaryTrayWnd"):
        hwnd = user32.FindWindowW(name, None)
        if hwnd:
            user32.ShowWindow(hwnd, 0)


def windows_theme(theme, announce=False):
    """Windows' own app mode, which the window's title bar follows
    (win32_window.cpp reads AppsUseLightTheme), to match the app's.
    [announce] tells running apps, as Settings does when it is switched."""
    import winreg
    with winreg.CreateKey(winreg.HKEY_CURRENT_USER,
                          r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize") as k:
        winreg.SetValueEx(k, "AppsUseLightTheme", 0, winreg.REG_DWORD, 0 if theme == "dark" else 1)
    if announce:
        result = ctypes.c_ulong()
        user32.SendMessageTimeoutW(0xFFFF, 0x001A, 0, ctypes.c_wchar_p("ImmersiveColorSet"),
                                   0x0002, 3000, ctypes.byref(result))


def title_bar(image):
    """The title bar's mean brightness, over its empty middle."""
    strip = image.crop((700, 12, 1200, 30)).convert("L")
    return sum(strip.getdata()) / (strip.width * strip.height)


def seed(theme, open_note, keys):
    for d in (DATA, LOCAL):
        if d.exists():
            shutil.rmtree(d)
    DATA.mkdir(parents=True)
    store = library.store(DATA, theme, open_note=open_note, keys=keys)
    library.write(DATA / "kapy-notes.json", store)
    # "How Tasks works", already put away (TaskFolds keeps it in a file of its own).
    library.write(DATA / "task-folds.json", {"howTasksWorks.v1": True, "taskDetailsHint.v1": True})


def take(name, theme, open_note, keys, steps, aumid, out, debug, windows=None):
    print(f"{name}:")
    stop_app()
    seed(theme, open_note, keys)
    windows_theme(windows or theme)
    subprocess.Popen(["explorer.exe", f"shell:AppsFolder\\{aumid}"])
    hwnd = None
    for _ in range(400):
        hwnd = find_window()
        if hwnd:
            break
        time.sleep(0.05)
    if not hwnd:
        raise RuntimeError("the window never appeared")
    if windows:
        # As soon as Windows says the window is visible: its first frames.
        first = ImageGrab.grab(all_screens=True)
        first.save(out / f"{name}-first-visible.png")
        r = window_rect(hwnd)
        print(f"    first visible at {r}")
    time.sleep(3)
    hide_taskbar()
    foreground(hwnd)
    place(hwnd)
    rest(hwnd)
    time.sleep(3)
    cx, cy, cw, ch = client(hwnd)
    print(f"    frame {frame(hwnd)}, client {cw} x {ch} at {cx},{cy}, dpi {user32.GetDpiForWindow(hwnd)}")
    grab(debug / f"{name}-0-start.png")
    for i, step in enumerate(steps, 1):
        kind, *args = step
        if kind == "click":
            click(hwnd, *args)
        elif kind == "key":
            key(*args)
        elif kind == "wait":
            time.sleep(*args)
            continue
        elif kind == "connect":
            connect(*args)
        elif kind == "windows":
            windows_theme(args[0], announce=True)
        elif kind == "colour":
            user32.PostMessageW(hwnd, 0x0320, 0, 0)  # WM_DWMCOLORIZATIONCOLORCHANGED
        elif kind == "expect":
            wanted, label = args
            rest(hwnd)
            time.sleep(0.8)
            image = grab(out / f"{name}-{label}.png")
            level = title_bar(image)
            seen = "dark" if level < 110 else "light"
            print(f"    {label}: title bar {level:.0f} ({seen}), wanted {wanted}")
            with open(out / "title-bar.txt", "a", encoding="utf-8") as log:
                log.write(f"{name}-{label}: app {theme}, title bar {level:.0f} ({seen}), wanted {wanted}\n")
            if seen != wanted:
                raise RuntimeError(f"{label}: the title bar is {seen}, not {wanted}")
            continue
        grab(debug / f"{name}-{i}-{kind}.png")
    rest(hwnd)
    time.sleep(1.5)
    if not placed(hwnd):
        raise RuntimeError(f"the window moved: frame {frame(hwnd)}, client {client(hwnd)}")
    if user32.GetForegroundWindow() != hwnd:
        raise RuntimeError("the window lost the foreground")
    image = grab(out / f"{name}.png")
    assert image.size == SIZE, image.size
    stamp = time.strftime("%a %d %b %Y %H:%M")
    if not stamp.startswith("Wed 09 Dec 2026"):
        raise RuntimeError(f"the clock moved to {stamp}")
    with open(out / "shots.txt", "a", encoding="utf-8") as log:
        log.write(f"{name}.png {image.size[0]}x{image.size[1]} theme={theme} note={open_note} at {stamp}\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--aumid", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--only")
    parser.add_argument("--set", default="store", choices=["store", "title-bar"])
    args = parser.parse_args()
    out = Path(args.out)
    debug = out / "debug"
    debug.mkdir(parents=True, exist_ok=True)
    failed = []
    for shot in SHOTS if args.set == "store" else TITLE_BAR:
        if args.only and args.only not in shot[0]:
            continue
        try:
            take(*shot[:5], args.aumid, out, debug, windows=shot[5] if len(shot) > 5 else None)
        except Exception as error:
            print(f"::error::{shot[0]}: {error}")
            failed.append(shot[0])
            grab(debug / f"{shot[0]}-failed.png")
    stop_app()
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
