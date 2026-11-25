"""Generate original brand artwork for the Sprout Family client.

All shapes are drawn from scratch with Pillow; no third-party artwork is used.
"""
from __future__ import annotations

import math
import os
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "client", "assets", "branding")
os.makedirs(OUT, exist_ok=True)

CREAM = (250, 246, 235)
INK = (35, 61, 48)
GREEN = (63, 139, 96)
GREEN_DARK = (36, 94, 68)
LIME = (147, 196, 125)
YELLOW = (247, 195, 87)
CORAL = (238, 137, 108)
SKY = (168, 214, 214)


def rounded(draw, box, radius, fill):
    draw.rounded_rectangle(box, radius=radius, fill=fill)


def leaf(draw, cx, cy, w, h, angle, fill):
    pts = []
    for i in range(61):
        t = i / 60
        # Two quadratic edges make a soft leaf.
        x = (1 - t) * (-w / 2) + t * (w / 2)
        edge = math.sin(math.pi * t) * h * 0.55
        pts.append((x, -edge))
    for i in range(60, -1, -1):
        t = i / 60
        x = (1 - t) * (-w / 2) + t * (w / 2)
        edge = math.sin(math.pi * t) * h * 0.55
        pts.append((x, edge * 0.45))
    a = math.radians(angle)
    out = []
    for x, y in pts:
        out.append((cx + x * math.cos(a) - y * math.sin(a), cy + x * math.sin(a) + y * math.cos(a)))
    draw.polygon(out, fill=fill)


def sparkle(draw, cx, cy, r, fill):
    draw.polygon(
        [
            (cx, cy - r),
            (cx + r * 0.28, cy - r * 0.28),
            (cx + r, cy),
            (cx + r * 0.28, cy + r * 0.28),
            (cx, cy + r),
            (cx - r * 0.28, cy + r * 0.28),
            (cx - r, cy),
            (cx - r * 0.28, cy - r * 0.28),
        ],
        fill=fill,
    )


def make_icon(size=1024):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    rounded(d, (24, 24, size - 24, size - 24), int(size * 0.24), CREAM)
    # Sun
    d.ellipse((size * 0.69, size * 0.15, size * 0.85, size * 0.31), fill=YELLOW)
    # Hills
    d.ellipse((-size * 0.20, size * 0.64, size * 0.72, size * 1.20), fill=LIME)
    d.ellipse((size * 0.38, size * 0.70, size * 1.12, size * 1.18), fill=GREEN)
    # Stem
    d.line([(size * 0.50, size * 0.74), (size * 0.50, size * 0.43)], fill=GREEN_DARK, width=int(size * 0.045))
    leaf(d, size * 0.47, size * 0.50, size * 0.27, size * 0.18, -18, GREEN_DARK)
    leaf(d, size * 0.53, size * 0.44, size * 0.25, size * 0.17, 196, GREEN)
    # Face
    d.ellipse((size * 0.455, size * 0.585, size * 0.485, size * 0.615), fill=INK)
    d.ellipse((size * 0.515, size * 0.585, size * 0.545, size * 0.615), fill=INK)
    d.arc((size * 0.465, size * 0.60, size * 0.535, size * 0.66), 20, 160, fill=INK, width=int(size * 0.012))
    # Cheeks
    d.ellipse((size * 0.42, size * 0.63, size * 0.465, size * 0.66), fill=CORAL)
    d.ellipse((size * 0.535, size * 0.63, size * 0.58, size * 0.66), fill=CORAL)
    sparkle(d, size * 0.31, size * 0.31, size * 0.035, YELLOW)
    sparkle(d, size * 0.24, size * 0.41, size * 0.022, CORAL)
    img.save(os.path.join(OUT, "app-icon.png"))

    # Small favicon
    img.resize((256, 256), Image.LANCZOS).save(os.path.join(OUT, "app-icon-256.png"))


def make_hero(w=1600, h=1100):
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    # Sky wash
    for y in range(h):
        t = y / h
        color = (
            int(244 + (213 - 244) * t),
            int(240 + (232 - 240) * t),
            int(226 + (211 - 226) * t),
            255,
        )
        d.line([(0, y), (w, y)], fill=color)
    # Sun halo
    glow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse((w * 0.66, h * 0.08, w * 0.90, h * 0.32), fill=(247, 195, 87, 70))
    glow = glow.filter(ImageFilter.GaussianBlur(40))
    img.alpha_composite(glow)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.71, h * 0.12, w * 0.85, h * 0.26), fill=YELLOW)
    # Clouds
    for cx, cy, s in [(0.20, 0.20, 1.0), (0.42, 0.12, 0.7), (0.86, 0.35, 0.6)]:
        for dx, dy, rr in [(-0.05, 0.01, 0.055), (0.0, -0.01, 0.07), (0.055, 0.012, 0.05)]:
            d.ellipse(
                (
                    w * (cx + dx * s) - w * rr * s,
                    h * (cy + dy * s) - h * rr * s,
                    w * (cx + dx * s) + w * rr * s,
                    h * (cy + dy * s) + h * rr * s,
                ),
                fill=(255, 255, 250, 210),
            )
    # Hills
    d.ellipse((-w * 0.25, h * 0.58, w * 0.80, h * 1.35), fill=(198, 225, 177))
    d.ellipse((w * 0.30, h * 0.66, w * 1.25, h * 1.40), fill=(147, 196, 125))
    d.ellipse((-w * 0.10, h * 0.80, w * 0.55, h * 1.45), fill=(63, 139, 96))
    # Path
    d.polygon(
        [(w * 0.44, h * 0.84), (w * 0.56, h * 0.84), (w * 0.69, h * 1.02), (w * 0.31, h * 1.02)],
        fill=(244, 223, 186),
    )
    # Big sprout friend
    cx, base = w * 0.50, h * 0.86
    d.line([(cx, base), (cx, h * 0.50)], fill=GREEN_DARK, width=int(w * 0.018))
    leaf(d, cx - w * 0.055, h * 0.58, w * 0.22, h * 0.13, -22, GREEN_DARK)
    leaf(d, cx + w * 0.06, h * 0.50, w * 0.20, h * 0.12, 200, GREEN)
    d.ellipse((cx - w * 0.085, base - h * 0.145, cx + w * 0.085, base + h * 0.06), fill=(250, 246, 235))
    d.ellipse((cx - w * 0.052, base - h * 0.09, cx - w * 0.026, base - h * 0.064), fill=INK)
    d.ellipse((cx + w * 0.026, base - h * 0.09, cx + w * 0.052, base - h * 0.064), fill=INK)
    d.arc((cx - w * 0.035, base - h * 0.075, cx + w * 0.035, base - h * 0.018), 15, 165, fill=INK, width=int(w * 0.005))
    d.ellipse((cx - w * 0.085, base - h * 0.045, cx - w * 0.055, base - h * 0.020), fill=CORAL)
    d.ellipse((cx + w * 0.055, base - h * 0.045, cx + w * 0.085, base - h * 0.020), fill=CORAL)
    # Little friends
    for fx, fy, color in [(0.29, 0.87, CORAL), (0.71, 0.89, SKY)]:
        d.ellipse((w * fx - 34, h * fy - 34, w * fx + 34, h * fy + 34), fill=color)
        d.ellipse((w * fx - 14, h * fy - 8, w * fx - 4, h * fy + 2), fill=INK)
        d.ellipse((w * fx + 4, h * fy - 8, w * fx + 14, h * fy + 2), fill=INK)
        d.arc((w * fx - 12, h * fy, w * fx + 12, h * fy + 18), 15, 165, fill=INK, width=4)
    # Stars and music notes
    for x, y, r, c in [(0.16, 0.33, 18, YELLOW), (0.35, 0.42, 12, CORAL), (0.79, 0.47, 14, YELLOW), (0.62, 0.30, 10, GREEN)]:
        sparkle(d, w * x, h * y, r, c)
    d.ellipse((w * 0.11, h * 0.55, w * 0.14, h * 0.59), fill=INK)
    d.line([(w * 0.14, h * 0.57), (w * 0.14, h * 0.49)], fill=INK, width=5)
    d.line([(w * 0.14, h * 0.49), (w * 0.17, h * 0.47)], fill=INK, width=5)
    img.save(os.path.join(OUT, "hero.png"))


def make_stage_badge(name, color, glyph):
    size = 256
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.ellipse((8, 8, size - 8, size - 8), fill=(255, 255, 255, 230))
    d.ellipse((18, 18, size - 18, size - 18), fill=color)
    d.ellipse((54, 54, size - 54, size - 54), fill=(255, 255, 255, 235))
    font = None
    for candidate in ["C:/Windows/Fonts/msyhbd.ttc", "C:/Windows/Fonts/msyh.ttc", "C:/Windows/Fonts/simhei.ttf"]:
        if os.path.exists(candidate):
            font = ImageFont.truetype(candidate, 86)
            break
    if font:
        d.text((size / 2, size / 2), glyph, fill=color, anchor="mm", font=font)
    else:
        d.ellipse((86, 86, size - 86, size - 86), fill=color)
    img.save(os.path.join(OUT, f"stage-{name}.png"))


if __name__ == "__main__":
    make_icon()
    make_hero()
    for n, c, g in [
        ("start", (244, 162, 97), "芽"),
        ("grow", (92, 141, 137), "叶"),
        ("advance", (120, 112, 176), "花"),
        ("master", (210, 143, 73), "果"),
    ]:
        make_stage_badge(n, c, g)
    print("brand artwork written to", OUT)
