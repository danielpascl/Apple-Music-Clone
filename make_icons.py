"""Generate Android launcher icons from one square source image.

Usage:  python make_icons.py path\\to\\icon.png [--bg "#1C1C1E"]
                                      [--foreground path\\to\\art.png]

Writes legacy PNGs plus an adaptive-icon foreground into
android/app/src/main/res/. Offline: needs only Pillow.

Legacy icons are drawn unmasked, so they want generous padding; the adaptive
foreground is inset to the 66% safe zone afterwards, so it can use art that
fills more of its own canvas. Pass --foreground for that second source.
"""

import argparse
import os
import sys

from PIL import Image

RES = os.path.join("android", "app", "src", "main", "res")

# Legacy launcher icon: one PNG per density, in dp -> px.
LEGACY = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}

# Adaptive foreground canvas is 108dp; the art must sit inside the central 66%
# safe zone or launchers will crop it.
ADAPTIVE = {
    "mipmap-mdpi": 108,
    "mipmap-hdpi": 162,
    "mipmap-xhdpi": 216,
    "mipmap-xxhdpi": 324,
    "mipmap-xxxhdpi": 432,
}

ANYDPI_XML = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
"""

COLOR_XML = """<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">%s</color>
</resources>
"""


def hex_to_rgb(value):
    raw = value.lstrip("#")
    if len(raw) == 3:
        raw = "".join(ch * 2 for ch in raw)
    if len(raw) != 6:
        raise SystemExit(f"Not a hex colour: {value}")
    return tuple(int(raw[i : i + 2], 16) for i in (0, 2, 4))


def load_square(path):
    img = Image.open(path).convert("RGBA")
    side = max(img.size)
    if img.width != img.height:
        # Pad rather than stretch so artwork keeps its proportions.
        canvas = Image.new("RGBA", (side, side), (0, 0, 0, 0))
        canvas.paste(img, ((side - img.width) // 2, (side - img.height) // 2))
        img = canvas
    return img


def write(img, folder, size, filename):
    target = os.path.join(RES, folder)
    os.makedirs(target, exist_ok=True)
    out = img.resize((size, size), Image.LANCZOS)
    out.save(os.path.join(target, filename), "PNG", optimize=True)
    return os.path.join(target, filename)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("source", help="square PNG/JPG/WebP, ideally 1024x1024")
    parser.add_argument(
        "--bg",
        default="#1C1C1E",
        help="adaptive background colour, used where the art is transparent",
    )
    parser.add_argument(
        "--foreground",
        default=None,
        help="optional square source for the adaptive layer (defaults to source)",
    )
    parser.add_argument(
        "--foreground-scale",
        type=float,
        default=0.66,
        help=(
            "fraction of the adaptive canvas the foreground occupies; use 1.0 "
            "for art that is already a full-bleed tile with its own shape"
        ),
    )
    args = parser.parse_args()

    if not os.path.isfile(args.source):
        raise SystemExit(f"No such file: {args.source}")
    if not os.path.isdir(RES):
        raise SystemExit(f"Run this from the project root; missing {RES}")

    art = load_square(args.source)
    print(f"source {art.width}x{art.height}")

    fg_source = args.foreground or args.source
    if not os.path.isfile(fg_source):
        raise SystemExit(f"No such file: {fg_source}")
    fg_art = load_square(fg_source)

    for folder, px in LEGACY.items():
        print("  wrote", write(art, folder, px, "ic_launcher.png"))

    # Adaptive foreground: centre the art inside the launcher safe zone.
    for folder, px in ADAPTIVE.items():
        inner = round(px * args.foreground_scale)
        layer = Image.new("RGBA", (px, px), (0, 0, 0, 0))
        scaled = fg_art.resize((inner, inner), Image.LANCZOS)
        off = (px - inner) // 2
        layer.paste(scaled, (off, off), scaled)
        print("  wrote", write(layer, folder, px, "ic_launcher_foreground.png"))

    anydpi = os.path.join(RES, "mipmap-anydpi-v26")
    os.makedirs(anydpi, exist_ok=True)
    with open(os.path.join(anydpi, "ic_launcher.xml"), "w", encoding="utf-8") as fh:
        fh.write(ANYDPI_XML)

    values = os.path.join(RES, "values")
    os.makedirs(values, exist_ok=True)
    colour_path = os.path.join(values, "ic_launcher_background.xml")
    if not os.path.exists(colour_path):
        with open(colour_path, "w", encoding="utf-8") as fh:
            fh.write(COLOR_XML % args.bg)
        print("  wrote", colour_path)

    print("done")


if __name__ == "__main__":
    sys.exit(main())
