"""Generate the family app's PWA icons from a small vector-like drawing.

Run from anywhere:
    python generate_pwa_icons.py ../client/web/icons
"""

from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image, ImageDraw

FOREST = (36, 94, 68, 255)
MOSS = (63, 139, 96, 255)
LIME = (147, 196, 125, 255)
SUN = (247, 195, 87, 255)
CREAM = (250, 246, 235, 255)
SUPERSAMPLE = 4


def leaf(size: int, angle: int) -> Image.Image:
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    cx, cy = size / 2, size / 2
    draw.ellipse(
        [cx - size * 0.34, cy - size * 0.13, cx + size * 0.34, cy + size * 0.13],
        fill=LIME,
    )
    draw.ellipse(
        [cx - size * 0.20, cy - size * 0.20, cx + size * 0.20, cy + size * 0.20],
        fill=MOSS,
    )
    return layer.rotate(angle, resample=Image.Resampling.BICUBIC, center=(cx, cy))


def draw_icon(px: int, maskable: bool) -> Image.Image:
    size = px * SUPERSAMPLE
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(canvas)

    if maskable:
        draw.rectangle([0, 0, size, size], fill=FOREST)
        safe = size * 0.58
    else:
        radius = size * 0.22
        draw.rounded_rectangle([0, 0, size, size], radius=radius, fill=CREAM)
        draw.ellipse(
            [size * 0.10, size * 0.10, size * 0.90, size * 0.90],
            fill=FOREST,
        )
        safe = size * 0.48

    center = size / 2
    # Sun
    sun_r = safe * 0.12
    draw.ellipse(
        [center + safe * 0.20 - sun_r, center - safe * 0.38 - sun_r,
         center + safe * 0.20 + sun_r, center - safe * 0.38 + sun_r],
        fill=SUN,
    )
    # Stem
    draw.rounded_rectangle(
        [center - safe * 0.035, center - safe * 0.05, center + safe * 0.035, center + safe * 0.42],
        radius=safe * 0.035,
        fill=LIME,
    )
    # Leaves, mirrored and tilted upward.
    left = leaf(int(safe * 1.15), 208)
    right = leaf(int(safe * 1.15), 332)
    offset = int(center - safe * 0.575)
    canvas.alpha_composite(left, (offset, int(center - safe * 0.68)))
    canvas.alpha_composite(right, (offset, int(center - safe * 0.68)))
    # Soil mound
    draw.ellipse(
        [center - safe * 0.46, center + safe * 0.30, center + safe * 0.46, center + safe * 0.62],
        fill=MOSS,
    )

    if not maskable:
        # Keep a transparent outside so the rounded tile floats cleanly.
        pass
    return canvas.resize((px, px), Image.Resampling.LANCZOS)


def main() -> None:
    out = Path(sys.argv[1] if len(sys.argv) > 1 else "icons")
    out.mkdir(parents=True, exist_ok=True)
    for px in (192, 512):
        draw_icon(px, maskable=False).save(out / f"Icon-{px}.png")
        draw_icon(px, maskable=True).save(out / f"Icon-maskable-{px}.png")
    favicon = draw_icon(64, maskable=False)
    favicon.save(out.parent / "favicon.png")
    print(f"Wrote icons to {out.resolve()}")


if __name__ == "__main__":
    main()
