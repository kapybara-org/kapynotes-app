"""Render the Finder window behind the app and Applications.

    python3 -m pip install pillow resvg-py
    python3 tool/generate_dmg_background.py

Commit both outputs. Finder needs each TIFF page at the same physical size.
"""

import io
from pathlib import Path

import resvg_py
from PIL import Image
from PIL.TiffImagePlugin import AppendingTiffWriter

ROOT = Path(__file__).resolve().parent.parent
DMG = ROOT / "packaging/dmg"
FONT = ROOT / "assets/fonts/Geist-Variable.ttf"


def render(scale: int) -> Image.Image:
    png = resvg_py.svg_to_bytes(
        svg_path=str(DMG / "background.svg"),
        zoom=scale,
        skip_system_fonts=True,
        font_data=[FONT.read_bytes()],
    )
    image = Image.open(io.BytesIO(png))
    if image.size != (640 * scale, 448 * scale) or image.getextrema()[3] != (255, 255):
        raise ValueError("Expected an opaque 640 × 448 point Finder background")
    return image.convert("RGB")


def main() -> None:
    standard, retina = render(1), render(2)
    standard.save(DMG / "background.png")
    output = io.BytesIO()
    with AppendingTiffWriter(output) as tiff:
        standard.save(tiff, "TIFF", compression="tiff_lzw", dpi=(72, 72))
        tiff.newFrame()
        retina.save(tiff, "TIFF", compression="tiff_lzw", dpi=(144, 144))
        tiff.newFrame()
    (DMG / "background.tiff").write_bytes(output.getvalue())


if __name__ == "__main__":
    main()
