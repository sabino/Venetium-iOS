#!/usr/bin/env python3
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
"""The app's icons from Venetium for Windows 10 Mobile's logo.

venetium-w10m's tiles are its white glyph on the system's accent colour; an
iOS icon is opaque, so the glyph goes on the colour of venetium-w10m's splash
screen (#1C1B22), at the share of the tile it has there.

    make-icons.py W10M_ASSETS     writes app/Resources/Icon*.png

W10M_ASSETS: venetium-w10m's app/VenetiumW10m/Assets (its LargeTile is the
glyph at its largest). Needs Pillow."""

import os
import sys

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RESOURCES = os.path.join(ROOT, "app", "Resources")
BACKGROUND = (0x1C, 0x1B, 0x22, 255)
# The glyph's width in the icon (venetium-w10m's 44-point logo: 192 of 256).
GLYPH_SHARE = 0.75

# Every icon iOS 5 to 9 looks for, iPhone's and iPad's (CFBundleIconFiles).
ICONS = {
    "Icon.png": 57, "Icon@2x.png": 114,
    "Icon-60@2x.png": 120, "Icon-60@3x.png": 180,
    "Icon-72.png": 72, "Icon-72@2x.png": 144,
    "Icon-76.png": 76, "Icon-76@2x.png": 152, "Icon-83.5@2x.png": 167,
    "Icon-Small.png": 29, "Icon-Small@2x.png": 58, "Icon-Small@3x.png": 87,
    "Icon-Small-40.png": 40, "Icon-Small-40@2x.png": 80,
    "Icon-Small-40@3x.png": 120,
    "Icon-Small-50.png": 50, "Icon-Small-50@2x.png": 100,
}


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    tile = Image.open(os.path.join(sys.argv[1], "LargeTile.scale-400.png"))
    tile = tile.convert("RGBA")
    glyph = tile.crop(tile.getbbox())
    for name, size in ICONS.items():
        icon = Image.new("RGBA", (size, size), BACKGROUND)
        side = round(size * GLYPH_SHARE)
        scaled = glyph.resize((side, side), Image.LANCZOS)
        offset = (size - side) // 2
        icon.alpha_composite(scaled, (offset, offset))
        icon.convert("RGB").save(os.path.join(RESOURCES, name), optimize=True)
    print("app/Resources: %d icons" % len(ICONS))


if __name__ == "__main__":
    main()
