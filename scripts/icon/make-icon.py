#!/usr/bin/env python3
"""Draws the Clicksmith "Glöd" icon and its companions from code. Run from the repository root:

    python3 scripts/icon/make-icon.py

Writes:
  Resources/AppIcon.png                1024 px classic icon (tile on the macOS icon grid, with shadow)
  Resources/AppIcon.iconset/*.png      the classic icon at every size iconutil wants (macOS 13-15)
  Resources/LogoTile.png               256 px tile without margin, for the app's own views and README
  Resources/AppIcon.icon/Assets/*.png  macOS 26 layers for Icon Composer: mouse.png and glow.png
                                       (the tile itself is the gradient fill in icon.json)
  Resources/MenuBar{Active,Paused,Stopped}[@2x].png   template images for the status item
  assets/brand/app-icon-concept.png    the icon for the README and release pages

Needs Pillow and NumPy. Every shape is defined on a 100-unit tile, so the art stays in one place.
"""
import math
import os

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SS = 4  # supersampling factor

# Palette (sRGB)
TILE_TOP = (217, 149, 96)      # warm copper
TILE_BOTTOM = (110, 48, 24)    # deep ember
MOUSE_TOP = (255, 250, 243)    # porcelain
MOUSE_BOTTOM = (226, 208, 188)
SPLIT = (214, 198, 180)
WHEEL_TOP = (255, 226, 170)
WHEEL_BOTTOM = (255, 196, 120)
GLOW = (255, 170, 84)
SPARK = (255, 226, 184)


# ---------- helpers -------------------------------------------------------------------------

def blank(px, mode="RGBA"):
    return Image.new(mode, (px, px), (0, 0, 0, 0) if mode == "RGBA" else 0)


def squircle_mask(px):
    """Rounded tile with the macOS icon corner (22.5 % of the side)."""
    big = Image.new("L", (px * SS, px * SS), 0)
    ImageDraw.Draw(big).rounded_rectangle([0, 0, px * SS - 1, px * SS - 1], radius=0.225 * px * SS, fill=255)
    return big.resize((px, px), Image.LANCZOS)


def mouse_outline(scale, ox=0.0, oy=0.0):
    """Top-down mouse on the 100-unit tile: x 28.5-71.5, y 18-84, rounder at the back."""
    cx, a, top, bot = 50.0, 21.5, 18.0, 84.0
    caps = {"top": (28.0, 2.4), "bot": (24.0, 2.2)}
    pts = []
    n_steps = 360
    for i in range(n_steps + 1):
        t = math.pi * (1 - i / n_steps)
        c, s = math.cos(t), math.sin(t)
        ry, n = caps["top"]
        x = cx + a * math.copysign(abs(c) ** (2 / n), c)
        yy = top + ry - ry * abs(s) ** (2 / n)
        pts.append(((x + ox) * scale, (yy + oy) * scale))
    for i in range(n_steps + 1):
        t = -math.pi * (i / n_steps)
        c, s = math.cos(t), math.sin(t)
        ry, n = caps["bot"]
        x = cx + a * math.copysign(abs(c) ** (2 / n), c)
        yy = bot - ry + ry * abs(s) ** (2 / n)
        pts.append(((x + ox) * scale, (yy + oy) * scale))
    return pts


def shape_mask(px, draw_fn, blur=0.0):
    big = Image.new("L", (px * SS, px * SS), 0)
    draw_fn(ImageDraw.Draw(big), px * SS / 100.0)
    if blur:
        big = big.filter(ImageFilter.GaussianBlur(blur * px * SS / 100.0))
    return big.resize((px, px), Image.LANCZOS)


def gradient(px, c0, c1, direction=(0.0, 1.0)):
    y, x = np.mgrid[0:px, 0:px].astype(np.float32) / max(px - 1, 1)
    dx, dy = direction
    t = (x * dx + y * dy) / (abs(dx) + abs(dy))
    t = np.clip(t, 0, 1)[..., None]
    c0 = np.array(c0, np.float32)
    c1 = np.array(c1, np.float32)
    rgb = c0 + (c1 - c0) * t
    a = np.full((px, px, 1), 255, np.float32)
    return Image.fromarray(np.concatenate([rgb, a], -1).astype(np.uint8), "RGBA")


def radial(px, center, radius, color, peak=1.0):
    y, x = np.mgrid[0:px, 0:px].astype(np.float32) * (100.0 / px)
    d = np.sqrt((x - center[0]) ** 2 + (y - center[1]) ** 2) / radius
    a = np.clip(1 - d, 0, 1) ** 1.6 * peak
    rgb = np.broadcast_to(np.array(color, np.float32), (px, px, 3))
    return Image.fromarray(np.concatenate([rgb, a[..., None] * 255], -1).astype(np.uint8), "RGBA")


def fill(px, color, mask, alpha=1.0):
    layer = Image.new("RGBA", (px, px), color + (0,))
    layer.putalpha(mask.point(lambda v: int(v * alpha)))
    return layer


def over(base, top):
    return Image.alpha_composite(base, top)


def star(d, s, cx, cy, r):
    """Four-point spark with concave sides."""
    pts = []
    for i in range(64):
        t = 2 * math.pi * i / 64
        c, sn = math.cos(t), math.sin(t)
        x = cx + r * math.copysign(abs(c) ** 3.2, c)
        y = cy + r * math.copysign(abs(sn) ** 3.2, sn)
        pts.append((x * s, y * s))
    d.polygon(pts, fill=255)


# ---------- the art -------------------------------------------------------------------------

def tile_layer(px):
    t = gradient(px, TILE_TOP, TILE_BOTTOM, (0.55, 1.0))
    # sheen across the top, like light on hot metal
    sheen = shape_mask(px, lambda d, s: d.ellipse([(38 - 72) * s, (-4 - 36) * s, (38 + 72) * s, (-4 + 36) * s], fill=255), blur=7.0)
    t = over(t, fill(px, (255, 255, 255), sheen, 0.16))
    # a warm bloom behind the wheel so the glow reads on the tile too
    t = over(t, radial(px, (50, 34), 46, (255, 168, 92), 0.28))
    return t


def mouse_layer(px, with_shadow):
    out = blank(px)
    if with_shadow:
        sh = shape_mask(px, lambda d, s: d.ellipse([(52 - 20) * s, (82.5 - 4.5) * s, (52 + 20) * s, (82.5 + 4.5) * s], fill=255), blur=3.6)
        out = over(out, fill(px, (50, 14, 0), sh, 0.45))
    body = shape_mask(px, lambda d, s: d.polygon(mouse_outline(s), fill=255))
    g = gradient(px, MOUSE_TOP, MOUSE_BOTTOM, (0.3, 1.0))
    g.putalpha(body)
    # soft shading on the lower right, from an offset copy of the body
    inner = shape_mask(px, lambda d, s: d.polygon(mouse_outline(s, -2.6, -3.2), fill=255), blur=2.4)
    shade = ImageChops.subtract(body, inner)
    g = over(g, fill(px, (150, 95, 60), shade, 0.30))
    # light edge along the top
    rim = shape_mask(px, lambda d, s: d.arc([31 * s, 20.5 * s, 69 * s, 69 * s], 196, 344, fill=255, width=max(1, int(1.1 * s))), blur=0.25)
    g = over(g, fill(px, (255, 255, 255), ImageChops.multiply(rim, body), 0.85))
    # the split between the two buttons
    split = shape_mask(px, lambda d, s: d.line([(50 * s, 19.5 * s), (50 * s, 45 * s)], fill=255, width=max(1, int(0.9 * s))))
    g = over(g, fill(px, SPLIT, ImageChops.multiply(split, body), 0.9))
    return over(out, g)


def glow_layer(px):
    out = radial(px, (50, 32), 17, GLOW, 0.95)
    wheel = shape_mask(px, lambda d, s: d.rounded_rectangle([46.5 * s, 25.5 * s, 53.5 * s, 38.5 * s], radius=3.5 * s, fill=255))
    wg = gradient(px, WHEEL_TOP, WHEEL_BOTTOM, (0.0, 1.0))
    wg.putalpha(wheel)
    out = over(out, wg)
    # ribs on the wheel
    ribs = shape_mask(px, lambda d, s: [d.line([(47.6 * s, y * s), (52.4 * s, y * s)], fill=255, width=max(1, int(0.3 * s))) for y in np.arange(28.4, 36.5, 2.0)])
    out = over(out, fill(px, (214, 128, 60), ImageChops.multiply(ribs, wheel), 0.18))
    spark = shape_mask(px, lambda d, s: star(d, s, 77, 22, 7.6))
    out = over(out, fill(px, SPARK, spark))
    return out


def tile_art(px):
    """The full tile, square and unmasked."""
    art = tile_layer(px)
    art = over(art, mouse_layer(px, True))
    art = over(art, glow_layer(px))
    return art


def masked_tile(px):
    art = tile_art(px)
    mask = squircle_mask(px)
    # thin light rim on the tile edge
    inner = squircle_mask(px).resize((px - 2 * max(1, px // 256), px - 2 * max(1, px // 256)), Image.LANCZOS)
    pad = Image.new("L", (px, px), 0)
    off = max(1, px // 256)
    pad.paste(inner, (off, off))
    rim = ImageChops.subtract(mask, pad)
    art = over(art, fill(px, (255, 255, 255), rim, 0.30))
    art.putalpha(ImageChops.multiply(art.getchannel("A"), mask))
    return art


def classic_icon(px):
    """macOS icon grid: the tile is 824/1024 of the canvas, with a soft drop shadow."""
    canvas = blank(px)
    tile_px = round(px * 824 / 1024)
    off = (px - tile_px) // 2
    tile = masked_tile(tile_px)
    sh = Image.new("L", (px, px), 0)
    sh.paste(tile.getchannel("A"), (off, off + round(px * 12 / 1024)))
    sh = sh.filter(ImageFilter.GaussianBlur(px * 14 / 1024))
    canvas = over(canvas, fill(px, (40, 16, 4), sh, 0.42))
    canvas.alpha_composite(tile, (off, off))
    return canvas


def small_icon(px):
    """Sizes up to 32 px are drawn at 1024 and reduced in steps, which keeps the wheel crisp."""
    big = classic_icon(1024)
    while big.width // 2 >= px * 2:
        big = big.resize((big.width // 2, big.width // 2), Image.LANCZOS)
    return big.resize((px, px), Image.LANCZOS)


# ---------- menu bar glyphs (template images: black + alpha) --------------------------------

def glyph(px, kind):
    s = px * SS / 18.0
    big = Image.new("L", (px * SS, px * SS), 0)
    d = ImageDraw.Draw(big)
    w = 1.5 * s
    faint = kind != "active"
    body = Image.new("L", big.size, 0)
    bd = ImageDraw.Draw(body)
    bd.rounded_rectangle([4.5 * s, 1.5 * s, 13.5 * s, 16.5 * s], radius=4.5 * s, outline=255, width=round(w))
    if kind == "active":
        bd.line([(9 * s, 1.5 * s), (9 * s, 6.5 * s)], fill=255, width=round(1.2 * s))
        bd.rounded_rectangle([7.9 * s, 3.4 * s, 10.1 * s, 7.4 * s], radius=1.1 * s, fill=255)
    big = Image.eval(body, lambda v: int(v * (0.55 if faint else 1.0)))
    d = ImageDraw.Draw(big)
    if kind == "paused":
        for x in (7.3, 10.7):
            d.rounded_rectangle([(x - 0.9) * s, 7.6 * s, (x + 0.9) * s, 13.4 * s], radius=0.9 * s, fill=255)
    if kind == "stopped":
        # knock out a gap around the slash, then draw it
        gap = Image.new("L", big.size, 0)
        ImageDraw.Draw(gap).line([(2.5 * s, 15.5 * s), (15.5 * s, 2.5 * s)], fill=255, width=round(3.6 * s))
        big = ImageChops.subtract(big, gap)
        d = ImageDraw.Draw(big)
        d.line([(2.8 * s, 15.2 * s), (15.2 * s, 2.8 * s)], fill=255, width=round(1.6 * s))
    a = big.resize((px, px), Image.LANCZOS)
    img = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    img.putalpha(a)
    return img


# ---------- write everything ----------------------------------------------------------------

def save(img, rel, dpi=None):
    path = os.path.join(ROOT, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if dpi:
        img.save(path, optimize=True, dpi=(dpi, dpi))
    else:
        img.save(path, optimize=True)
    print("wrote", rel)


def main():
    master = classic_icon(1024)
    save(master, "Resources/AppIcon.png")
    for base in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = base * scale
            img = master if px == 1024 else (small_icon(px) if px <= 32 else classic_icon(px))
            name = f"icon_{base}x{base}{'@2x' if scale == 2 else ''}.png"
            save(img, f"Resources/AppIcon.iconset/{name}", 144 if scale == 2 else 72)
    save(masked_tile(256), "Resources/LogoTile.png")
    save(masked_tile(1024), "assets/brand/app-icon-concept.png")

    # macOS 26 layers: 1024 pt canvas = the tile. The system adds the glass, edge and shadow.
    save(mouse_layer(1024, False), "Resources/AppIcon.icon/Assets/mouse.png")
    save(glow_layer(1024), "Resources/AppIcon.icon/Assets/glow.png")

    for kind, name in (("active", "MenuBarActive"), ("paused", "MenuBarPaused"), ("stopped", "MenuBarStopped")):
        save(glyph(18, kind), f"Resources/{name}.png", 72)
        save(glyph(36, kind), f"Resources/{name}@2x.png", 144)


if __name__ == "__main__":
    main()
