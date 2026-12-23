"""Draws the Microsoft Store package's tiles and icons.

    python3 tool/generate_msix_assets.py

Writes packaging/windows/msix/Assets/, which AppxManifest.xml names. The
small taskbar and Start sizes (targetsize-16 to 256) are the frames of
windows/runner/resources/app_icon.ico, the designer's pack tuned to whole
pixels; the scaled tiles are drawn from assets/branding/kapynotes_mark_soft.png,
the transparent rounded-tile master. Run it again after a brand change.
"""

from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "packaging/windows/msix/Assets"
ICO = ROOT / "windows/runner/resources/app_icon.ico"
MARK = ROOT / "assets/branding/kapynotes_mark_soft.png"

# The share of a tile the mark fills, so it sits in Start like other apps'
# icons rather than edge to edge.
TILE_FILL = 0.66


def mark(size: int) -> Image.Image:
    return Image.open(MARK).convert("RGBA").resize((size, size), Image.LANCZOS)


def tile(width: int, height: int, fill: float) -> Image.Image:
    canvas = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    side = round(min(width, height) * fill)
    canvas.alpha_composite(mark(side), ((width - side) // 2, (height - side) // 2))
    return canvas


def save(image: Image.Image, name: str) -> None:
    image.save(OUT / name, optimize=True)


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for old in OUT.glob("*.png"):
        old.unlink()

    ico = Image.open(ICO)
    for size in (16, 24, 32, 48, 256):
        ico.size = (size, size)
        frame = ico.copy().convert("RGBA")
        save(frame, f"Square44x44Logo.targetsize-{size}.png")
        save(frame, f"Square44x44Logo.targetsize-{size}_altform-unplated.png")

    for scale in (100, 125, 150, 200, 400):
        factor = scale / 100
        save(tile(round(44 * factor), round(44 * factor), 1.0),
             f"Square44x44Logo.scale-{scale}.png")
        save(tile(round(150 * factor), round(150 * factor), TILE_FILL),
             f"Square150x150Logo.scale-{scale}.png")
        save(tile(round(71 * factor), round(71 * factor), TILE_FILL),
             f"SmallTile.scale-{scale}.png")
        save(tile(round(310 * factor), round(150 * factor), TILE_FILL),
             f"Wide310x150Logo.scale-{scale}.png")
        save(tile(round(50 * factor), round(50 * factor), 1.0),
             f"StoreLogo.scale-{scale}.png")


if __name__ == "__main__":
    main()
