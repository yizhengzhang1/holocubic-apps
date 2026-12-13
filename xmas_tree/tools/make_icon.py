"""Generate xmas_tree/package/main.png (128x128 RGBA launcher icon).

Usage (repo root): python3 xmas_tree/tools/make_icon.py
Draws at 4x and downsamples so the particle dots stay crisp but anti-aliased.
"""
import math
import random
from pathlib import Path

from PIL import Image, ImageDraw

S = 4
N = 128 * S
OUT = Path(__file__).resolve().parents[1] / "package" / "main.png"

TREE_COLORS = [(0x3D, 0x6B, 0xFF)] * 30 + [(0x6F, 0xB4, 0xFF)] * 22 + [(0xF2, 0xF6, 0xFF)] * 18 \
    + [(0x7C, 0xF4, 0xFF)] * 8 + [(0xFF, 0x7A, 0xD9)] * 8 + [(0xFF, 0xD6, 0x6B)] * 7 + [(0x5C, 0xFF, 0x8A)] * 7


def dot(d, x, y, r, c):
    d.rectangle([x - r, y - r, x + r, y + r], fill=c)


def flake(d, cx, cy, L, c):
    for k in range(6):
        th = math.radians(90 + k * 60)
        x2, y2 = cx + math.cos(th) * L, cy + math.sin(th) * L
        d.line([cx, cy, x2, y2], fill=c, width=S)
        bx, by = cx + math.cos(th) * L * 0.55, cy + math.sin(th) * L * 0.55
        for side in (-1, 1):
            t2 = th + side * math.pi / 3
            d.line([bx, by, bx + math.cos(t2) * L * 0.3, by + math.sin(t2) * L * 0.3], fill=c, width=S)


def main():
    rng = random.Random(25)
    im = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([0, 0, N - 1, N - 1], radius=26 * S, fill=(6, 9, 18, 255))

    cx, top, h, R, tilt = 64 * S, 30 * S, 82 * S, 31 * S, 0.24
    # back + front tree particles
    pts = []
    for _ in range(330):
        t = 0.04 + 0.96 * math.sqrt(rng.random())
        edge = R * t * (0.8 + 0.2 * ((t * 4.3) % 1))
        r = edge * (0.86 + 0.14 * rng.random())
        a = rng.random() * 2 * math.pi
        s = math.sin(a)
        pts.append((s, cx + r * math.cos(a), top + h * t + r * s * tilt, rng.choice(TREE_COLORS)))
    pts.sort()
    for s, x, y, c in pts:
        f = 1.0 if s > 0.3 else (0.62 if s > -0.45 else 0.34)
        col = tuple(int(v * f) for v in c)
        dot(d, x, y, 1.6 * S if rng.random() < 0.18 else 1.1 * S, col)
    # garland
    for k in range(160):
        s1 = k / 159
        t = 0.05 + 0.95 * s1
        a = s1 * 4.5 * 2 * math.pi + 0.6
        s = math.sin(a)
        if s < 0:
            continue
        r = R * t + 1.5 * S
        x, y = cx + r * math.cos(a), top + h * t + r * s * tilt
        c = tuple(int(a1 + (b1 - a1) * s1) for a1, b1 in zip((0xB4, 0xDC, 0xFF), (0x8C, 0xFF, 0xC0)))
        dot(d, x, y, 1.0 * S, c)
    # base ring
    base = top + h + 4 * S
    for k in range(70):
        a = k / 70 * 2 * math.pi
        r = R * 1.35
        dot(d, cx + r * math.cos(a), base + r * math.sin(a) * tilt, 0.9 * S,
            rng.choice([(0x5C, 0xFF, 0xA0), (0x4D, 0x7C, 0xFF), (0xE8, 0xF4, 0xFF)]))
    # star
    sy = top - 7 * S
    for dx, dy, L, c in ((1, 0, 9, (0xC8, 0xFF, 0xD8)), (0, 1, 9, (0xC8, 0xFF, 0xD8)),
                         (1, 1, 5, (255, 255, 255)), (1, -1, 5, (255, 255, 255))):
        d.line([cx - dx * L * S, sy - dy * L * S, cx + dx * L * S, sy + dy * L * S], fill=c, width=S)
    dot(d, cx, sy, 1.6 * S, (255, 255, 255))
    # firework (upper left)
    fx, fy = 27 * S, 30 * S
    for k in range(26):
        a = k / 26 * 2 * math.pi + rng.random() * 0.15
        v = 0.55 + 0.45 * rng.random()
        r2, r1 = 17 * S * v, 9 * S * v
        c = (0x45, 0xEE, 0xD6) if rng.random() > 0.2 else rng.choice([(0xFF, 0x4A, 0x3A), (0xFF, 0xE3, 0x6A), (255, 255, 255)])
        d.line([fx + math.cos(a) * r1, fy + math.sin(a) * r1 + 1.5 * S * v,
                fx + math.cos(a) * r2, fy + math.sin(a) * r2 + 3 * S * v], fill=c, width=S)
    # snowflakes
    flake(d, 104 * S, 26 * S, 7 * S, (0xCF, 0xE8, 0xFF))
    flake(d, 108 * S, 74 * S, 5 * S, (0x9C, 0xC8, 0xFF))
    flake(d, 18 * S, 84 * S, 5 * S, (0xB5, 0x9C, 0xFF))
    for x, y in ((92, 46), (30, 58), (112, 100), (14, 108), (84, 16)):
        dot(d, x * S, y * S, 0.9 * S, (0xDD, 0xEB, 0xFF))

    # re-apply rounded mask after drawing so nothing leaks past the corners
    mask = Image.new("L", (N, N), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, N - 1, N - 1], radius=26 * S, fill=255)
    im.putalpha(Image.composite(im.getchannel("A"), mask, mask))
    im = im.resize((128, 128), Image.LANCZOS)
    im.save(OUT)
    print(OUT, im.size)


if __name__ == "__main__":
    main()
