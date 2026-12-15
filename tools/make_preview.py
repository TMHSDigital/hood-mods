"""Draws docs/images/graffiti-preview.png: the Drip, Chrome and Neon tags on a brick wall.

Usage: python tools/make_preview.py [out.png]
Needs Pillow. Built from the committed tag images, so rerun it whenever they
change (tests/test_make_preview.py checks it is up to date).
"""
import random
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
TAGS = [ROOT / "drip_graffiti/replace/assets/Community/Graffiti/tuffd.png",
        ROOT / "chrome_graffiti/replace/assets/Community/Graffiti/tuffd.png",
        ROOT / "neon_graffiti/replace/assets/Community/Graffiti/tuffd.png"]  # left to right
OUT = ROOT / "docs/images/graffiti-preview.png"
W, H, TAG = 1560, 560, 520


def brick_wall(w, h, rng):
    wall = Image.new("RGB", (w, h), (58, 52, 50))  # mortar
    d = ImageDraw.Draw(wall)
    bw, bh, gap = 96, 40, 6
    for row, y in enumerate(range(0, h, bh + gap)):
        offset = -(bw // 2) if row % 2 else 0
        for x in range(offset, w, bw + gap):
            shade = rng.randint(-14, 14)
            base = (118 + shade, 62 + shade // 2, 52 + shade // 2)
            d.rectangle([x, y, x + bw, y + bh], fill=base)
    # grime: soft dark blotches so the wall isn't flat
    grime = Image.new("L", (w, h), 0)
    gd = ImageDraw.Draw(grime)
    for _ in range(40):
        cx, cy, r = rng.randint(0, w), rng.randint(0, h), rng.randint(30, 120)
        gd.ellipse([cx - r, cy - r, cx + r, cy + r], fill=rng.randint(20, 60))
    grime = grime.filter(ImageFilter.GaussianBlur(40))
    return Image.composite(Image.new("RGB", (w, h), (20, 18, 18)), wall, grime)


def main(out=OUT):
    rng = random.Random(11)
    img = brick_wall(W, H, rng).convert("RGBA")
    for i, path in enumerate(TAGS):
        with Image.open(path) as tag:
            tag = tag.convert("RGBA").resize((TAG, TAG), Image.LANCZOS)
        img.alpha_composite(tag, (i * (W // len(TAGS)), (H - TAG) // 2))
    out = Path(out)
    out.parent.mkdir(parents=True, exist_ok=True)
    img.convert("RGB").save(out, optimize=True)
    print(out.relative_to(ROOT).as_posix() if out.is_relative_to(ROOT) else out, img.size)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else OUT)
