#!/usr/bin/env python3
"""Draws the DMG window background (660x400 pt) at 1x and 2x.

Run once after changing the design; the PNGs are committed.
  python3 scripts/dmg/make-background.py [path/to/Inter-folder]
Layout must match scripts/dmg/settings.py (icons at x=165 and x=495, y=190).
"""
import math, os, sys
from PIL import Image, ImageDraw, ImageFont

FONT_DIR = sys.argv[1] if len(sys.argv) > 1 else "/usr/share/fonts/opentype/inter"
OUT = os.path.dirname(os.path.abspath(__file__))
W, H = 660, 400
PAPER_TOP, PAPER_BOTTOM = (247, 244, 239), (239, 234, 227)
INK, MUTE, COPPER = (31, 28, 25), (109, 100, 91), (160, 96, 58)
GLOW = (217, 138, 61)  # the "Glöd" icon's ember, at the arrow's tip


def font(name, size):
    return ImageFont.truetype(os.path.join(FONT_DIR, name), size)


def draw(scale):
    ss = scale * 4  # supersample, then downsample for smooth curves
    img = Image.new("RGB", (W * ss, H * ss))
    px = ImageDraw.Draw(img)
    for y in range(H * ss):
        t = y / (H * ss - 1)
        c = tuple(round(a + (b - a) * t) for a, b in zip(PAPER_TOP, PAPER_BOTTOM))
        px.line([(0, y), (W * ss, y)], fill=c)

    def text(s, y, f, fill):
        x0, y0, x1, y1 = px.textbbox((0, 0), s, font=f)
        px.text(((W * ss - (x1 - x0)) / 2 - x0, y * ss), s, font=f, fill=fill)

    text("Install Clicksmith", 40, font("Inter-SemiBold.otf", 22 * ss), INK)
    text("Drag Clicksmith onto the Applications folder.", 74, font("Inter-Regular.otf", 14 * ss), MUTE)
    text("Then open it from Applications. A short guide sets up the rest.", 352,
         font("Inter-Regular.otf", 12 * ss), MUTE)

    # Dotted arc from the app icon to Applications, with a soft arrowhead.
    cx, cy, r = 330, 300, 150
    a0, a1 = math.radians(232), math.radians(308)
    steps = 15
    for i in range(steps):
        a = a0 + (a1 - a0) * i / (steps - 1)
        x, y = cx + r * math.cos(a), cy + r * math.sin(a)
        d = (2.2 + 0.8 * i / (steps - 1)) * ss
        t = i / (steps - 1)
        c = tuple(round(p + (q - p) * t) for p, q in zip(COPPER, GLOW))
        px.ellipse([x * ss - d, y * ss - d, x * ss + d, y * ss + d], fill=c)
    tip_a = a1 + math.radians(5)
    tx, ty = cx + r * math.cos(tip_a), cy + r * math.sin(tip_a)
    tangent = tip_a + math.pi / 2
    size = 11
    back = (tx - size * math.cos(tangent), ty - size * math.sin(tangent))
    left = (back[0] + 6 * math.cos(tangent + math.pi / 2), back[1] + 6 * math.sin(tangent + math.pi / 2))
    right = (back[0] - 6 * math.cos(tangent + math.pi / 2), back[1] - 6 * math.sin(tangent + math.pi / 2))
    px.polygon([(tx * ss, ty * ss), (left[0] * ss, left[1] * ss), (right[0] * ss, right[1] * ss)], fill=GLOW)

    return img.resize((W * scale, H * scale), Image.LANCZOS)


draw(1).save(os.path.join(OUT, "background.png"), optimize=True)
out2 = draw(2)
out2.info["dpi"] = (144, 144)
out2.save(os.path.join(OUT, "background@2x.png"), dpi=(144, 144), optimize=True)
print("wrote background.png and background@2x.png")
