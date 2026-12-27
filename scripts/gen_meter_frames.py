#!/usr/bin/env python3
"""Regenerate TokenBar's four looping meter levels for both menu bar themes (Pillow)."""
from math import cos, radians, sin, tau
from pathlib import Path

from PIL import Image, ImageDraw

RESOURCES = Path(__file__).resolve().parents[1] / "Sources/TokenBar/Resources"
SIZE = 48  # 16 pt at 3x
SCALE = 12  # supersample the mask for smooth subpixel motion
FPS = 24
FRAMES = FPS * 6
HEIGHTS = ((5, 6, 7), (6, 9, 11), (8, 12, 15), (10, 15, 19))


def box(x, y, width, height):
    return (round(x * SCALE), round(y * SCALE),
            round((x + width) * SCALE) - 1, round((y + height) * SCALE) - 1)


def gauge():
    # B-Meter's open ring, round terminals and detached indicator.
    mask = Image.new("L", (SIZE * SCALE, SIZE * SCALE))
    draw = ImageDraw.Draw(mask)
    draw.arc(box(2, 2, 44, 44), 0, 285, fill=255, width=6 * SCALE)
    for angle in (0, radians(285)):
        draw.ellipse(box(21 + 19 * cos(angle), 21 + 19 * sin(angle), 6, 6), fill=255)
    draw.ellipse(box(35, 7, 8, 8), fill=255)
    return mask


def main():
    ring = gauge()
    for level, heights in enumerate(HEIGHTS):
        outputs = [(RESOURCES / f"anim-meter{level}{suffix}", Image.new("RGBA", (SIZE, SIZE), ink))
                   for suffix, ink in (("", "white"), ("-light", "black"))]
        for directory, _ in outputs:
            directory.mkdir(exist_ok=True)
        for frame in range(FRAMES):
            mask = ring.copy()
            draw = ImageDraw.Draw(mask)
            phase = tau * frame / FRAMES
            for i, height in enumerate(heights):
                # Stagger the peaks; integer harmonics close the loop at every level.
                wave = 0.7 * sin(3 * phase - i) + 0.3 * sin(5 * phase + i)
                h = max(5, height + (1 + level * 0.5) * wave)
                draw.rounded_rectangle(box(13.5 + 8 * i, 33 - h, 5, h),
                                       radius=2.5 * SCALE, fill=255)
            alpha = mask.resize((SIZE, SIZE), Image.Resampling.LANCZOS)
            for directory, image in outputs:
                image.putalpha(alpha)
                image.save(directory / f"frame-{frame:03d}.png")


if __name__ == "__main__":
    main()
