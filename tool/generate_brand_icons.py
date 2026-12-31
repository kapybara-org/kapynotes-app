"""Draws every system's app icon, tray icon and store icon from the masters.

    python3 -m pip install pillow resvg-py
    python3 tool/generate_brand_icons.py

Run from anywhere; paths are taken from this file. The masters are the SVGs
in assets/branding/ (KAP-1099), and assets/branding/README.md says which one
serves which size. Every PNG, ICO and ICNS this writes is rendered straight
from the master for its size, never shrunk from a larger bitmap, so the 16
and 32 crops are the ones the designer drew for those sizes. The output is
committed; nothing in a build runs this.
"""

import io
import struct
from pathlib import Path

import resvg_py
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
MASTERS = ROOT / "assets/branding"


def render(master: str, width: int, height: int | None = None) -> Image.Image:
    png = resvg_py.svg_to_bytes(
        svg_path=str(MASTERS / f"{master}.svg"),
        width=width,
        height=height or width,
    )
    return Image.open(io.BytesIO(bytes(png))).convert("RGBA")


def family(name: str, px: int) -> str:
    """The master a tile family draws at px: its own 16 and 32 crops below
    24 and 48 px, the full drawing from 48 up."""
    if px < 24:
        return f"{name}-16"
    if px < 48:
        return f"{name}-32"
    return name


def opaque(image: Image.Image) -> Image.Image:
    if image.getchannel("A").getextrema()[0] != 255:
        raise SystemExit("an opaque master rendered with transparent pixels")
    return image.convert("RGB")


def save(image: Image.Image, path: str) -> None:
    out = ROOT / path
    out.parent.mkdir(parents=True, exist_ok=True)
    image.save(out, optimize=True)


def ios() -> None:
    icons = "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    for master, name in (
        ("iphone-light", "Icon-App-1024x1024@1x.png"),
        ("iphone-dark", "Icon-App-1024x1024-dark.png"),
        ("iphone-tinted", "Icon-App-1024x1024-tinted.png"),
    ):
        save(opaque(render(master, 1024)), f"{icons}/{name}")
    # The launch screen shows the first screens' tile, 112 pt across.
    launch = "ios/Runner/Assets.xcassets/LaunchImage.imageset"
    for scale, suffix in ((1, ""), (2, "@2x"), (3, "@3x")):
        save(render("app-tile", 112 * scale), f"{launch}/LaunchImage{suffix}.png")


ANDROID_DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}


def circle(px: int) -> Image.Image:
    big = Image.new("L", (px * 4, px * 4), 0)
    ImageDraw.Draw(big).ellipse((0, 0, px * 4 - 1, px * 4 - 1), fill=255)
    return big.resize((px, px), Image.LANCZOS)


def android() -> None:
    res = "android/app/src/main/res"
    for density, factor in ANDROID_DENSITIES.items():
        layer = round(108 * factor)
        save(render("android-background", layer), f"{res}/mipmap-{density}/ic_launcher_background.png")
        save(render("android-foreground", layer), f"{res}/mipmap-{density}/ic_launcher_foreground.png")
        themed = render("android-themed", layer)
        white = Image.new("RGBA", themed.size, (255, 255, 255, 0))
        white.putalpha(themed.getchannel("A"))
        save(white, f"{res}/mipmap-{density}/ic_launcher_monochrome.png")

        # Before adaptive icons: the launcher's middle 72 of the 108, in a
        # circle, the stack drawn at the size it shows.
        legacy = round(48 * factor)
        full = round(legacy * 108 / 72)
        stack = render("android-background", full)
        stack.alpha_composite(render("android-foreground", full))
        edge = (full - legacy) // 2
        icon = stack.crop((edge, edge, edge + legacy, edge + legacy))
        icon.putalpha(circle(legacy))
        save(icon, f"{res}/mipmap-{density}/ic_launcher.png")

    # Google Play: the iPhone drawing, square and unmasked.
    save(opaque(render("iphone-light", 512)), "packaging/store-assets/play-store/icon-512.png")


MAC_SIZES = (16, 32, 64, 128, 256, 512, 1024)

# Each ICNS element and the pixel size it holds: 16, 32, 128, 256 and 512 pt
# at 1x, then at 2x.
ICNS_TYPES = (
    (b"ic04", 16), (b"ic05", 32), (b"ic07", 128), (b"ic08", 256), (b"ic09", 512),
    (b"ic11", 32), (b"ic12", 64), (b"ic13", 256), (b"ic14", 512), (b"ic10", 1024),
)
# The two that hold packed channels; macOS shows a PNG at these sizes as static.
ICNS_ARGB = (b"ic04", b"ic05")


def icns_pack(channel: bytes) -> bytes:
    """ICNS's run-length packing: a byte n under 128 is followed by n + 1
    bytes to copy, and one from 128 up repeats the next byte n - 125 times."""
    out = bytearray()
    at = 0
    while at < len(channel):
        run = 1
        while run < 130 and channel[at + run : at + run + 1] == channel[at : at + 1]:
            run += 1
        if run >= 3:
            out += bytes((run + 125, channel[at]))
            at += run
            continue
        start = at
        while at < len(channel) and at - start < 128 and channel[at : at + 3] != channel[at : at + 1] * 3:
            at += 1
        out += bytes((at - start - 1,)) + channel[start:at]
    return bytes(out)


def icns_element(kind: bytes, frame: Image.Image) -> bytes:
    if kind in ICNS_ARGB:
        data = b"ARGB" + b"".join(icns_pack(frame.getchannel(c).tobytes()) for c in "ARGB")
    else:
        png = io.BytesIO()
        frame.save(png, "PNG", optimize=True)
        data = png.getvalue()
    return kind + struct.pack(">I", 8 + len(data)) + data


def mac() -> None:
    icons = "macos/Runner/Assets.xcassets/AppIcon.appiconset"
    frames = {px: render(family("mac", px), px) for px in MAC_SIZES}
    for px, frame in frames.items():
        save(frame, f"{icons}/app_icon_{px}.png")
    # The disk image's own icon, for the mounted volume in Finder. Written by
    # hand because Pillow leaves out the 16 and 32 px frames at 1x.
    chunks = b"".join(icns_element(kind, frames[px]) for kind, px in ICNS_TYPES)
    (ROOT / "packaging/dmg/VolumeIcon.icns").write_bytes(b"icns" + struct.pack(">I", 8 + len(chunks)) + chunks)
    # The menu bar's template: black on clear, 18 pt, and macOS colours it.
    save(render("menu-bar", 36), "assets/branding/kapynotes_tray_macos.png")


def ico(path: str, sizes: tuple[int, ...]) -> None:
    frames = [render(family("windows-linux", px), px) for px in sizes]
    out = ROOT / path
    frames[-1].save(out, sizes=[(px, px) for px in sizes], append_images=frames[:-1])


def windows() -> None:
    ico("windows/runner/resources/app_icon.ico", (16, 20, 24, 32, 40, 48, 64, 256))
    # The notification area can't say whether its panel is light or dark, so
    # it carries the app's own tile, as the masters' README says to.
    ico("assets/branding/kapynotes_tray_windows.ico", (16, 20, 24, 32, 48))
    # A reminder's toast shows this beside its words.
    save(render("windows-linux", 96), "assets/branding/kapynotes_notification.png")

    # The installer's mark, in the top right of every page but the last:
    # transparent, with an even inset from the window's edge.
    side, inset = 159, round(159 * 0.14)
    small = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    small.alpha_composite(render(family("windows-linux", side - 2 * inset), side - 2 * inset), (inset, inset))
    save(small, "packaging/windows/wizard-small.png")
    # The tall panel's mark, at the 230 px generate_windows_installer_art.swift
    # draws it, so the Mac script never shrinks a bigger bitmap. Not committed.
    save(render("windows-linux", 230), "build/branding/installer-mark.png")

    msix = ROOT / "packaging/windows/msix/Assets"
    for old in msix.glob("*.png"):
        old.unlink()
    for px in (16, 24, 32, 48, 256):
        frame = render(family("windows-linux", px), px)
        save(frame, f"{msix.relative_to(ROOT)}/Square44x44Logo.targetsize-{px}.png")
        save(frame, f"{msix.relative_to(ROOT)}/Square44x44Logo.targetsize-{px}_altform-unplated.png")

    def tile(width: int, height: int, fill: float) -> Image.Image:
        canvas = Image.new("RGBA", (width, height), (0, 0, 0, 0))
        side = round(min(width, height) * fill)
        canvas.alpha_composite(render(family("windows-linux", side), side), ((width - side) // 2, (height - side) // 2))
        return canvas

    # The share of a Start tile the icon fills, as other apps' icons do.
    fill = 0.66
    for scale in (100, 125, 150, 200, 400):
        f = scale / 100
        for name, width, height, share in (
            ("Square44x44Logo", 44, 44, 1.0),
            ("Square150x150Logo", 150, 150, fill),
            ("SmallTile", 71, 71, fill),
            ("Wide310x150Logo", 310, 150, fill),
            ("StoreLogo", 50, 50, 1.0),
        ):
            save(tile(round(width * f), round(height * f), share), f"{msix.relative_to(ROOT)}/{name}.scale-{scale}.png")


def linux() -> None:
    for px in (16, 24, 32, 48, 64, 128, 256, 512):
        save(render(family("windows-linux", px), px), f"linux/runner/resources/icons/{px}.png")
    # An indicator shows at 22 to 24 px, the 32 crop's size; drawn at 48 so a
    # 2x panel stays sharp. Its panel's colour is unknown, so it is the tile.
    save(render("windows-linux-32", 48), "assets/branding/kapynotes_tray_linux.png")


def main() -> None:
    ios()
    android()
    mac()
    windows()
    linux()
    print("Wrote every system's icon from assets/branding/*.svg")


if __name__ == "__main__":
    main()
