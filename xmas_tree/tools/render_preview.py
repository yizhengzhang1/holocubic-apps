"""Render frames dumped by `tests/smoke_test.lua dump` into 320x240 PNG previews.

Usage (repo root):
  npx -y -p fengari-node-cli fengari xmas_tree/tests/smoke_test.lua dump > frames.txt
  python3 xmas_tree/tools/render_preview.py frames.txt out_dir [scale]

Approximates the firmware canvas: rects are filled boxes, lines are 1px Bresenham,
sprites are the pixels drawn onto the keyed sprite canvas (black = transparent),
text (clock) uses DejaVu Sans as a stand-in for the firmware's Montserrat.
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

FONT_PATH = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
_fonts = {}


def font(size):
    if size not in _fonts:
        try:
            _fonts[size] = ImageFont.truetype(FONT_PATH, size)
        except OSError:
            _fonts[size] = ImageFont.load_default()
    return _fonts[size]


def rgb(c):
    c = int(c)
    return ((c >> 16) & 255, (c >> 8) & 255, c & 255)


def bresenham(x1, y1, x2, y2):
    dx, dy = abs(x2 - x1), -abs(y2 - y1)
    sx, sy = (1 if x1 < x2 else -1), (1 if y1 < y2 else -1)
    err = dx + dy
    while True:
        yield x1, y1
        if x1 == x2 and y1 == y2:
            return
        e2 = 2 * err
        if e2 >= dy:
            err += dy
            x1 += sx
        if e2 <= dx:
            err += dx
            y1 += sy


def main():
    src, out_dir = Path(sys.argv[1]), Path(sys.argv[2])
    scale = int(sys.argv[3]) if len(sys.argv) > 3 else 2
    out_dir.mkdir(parents=True, exist_ok=True)
    sprites, frames, current = {}, [], None
    for line in src.read_text().splitlines():
        parts = line.split()
        if not parts:
            continue
        tag = parts[0]
        if tag == "S":
            sprites[int(parts[1])] = [tuple(int(v) for v in p.split(",")) for p in parts[2:]]
        elif tag == "F":
            current = (int(parts[1]), [])
        elif tag == "E" and current:
            frames.append(current)
            current = None
        elif current and tag in "RLI":
            current[1].append((tag, [int(v) for v in parts[1:]]))
        elif current and tag == "T":
            current[1].append((tag, [int(v) for v in parts[1:7]] + [" ".join(parts[7:])]))
    for number, ops in frames:
        im = Image.new("RGB", (320, 240), (0, 0, 0))
        px = im.load()
        draw = ImageDraw.Draw(im)

        def put(x, y, c):
            if 0 <= x < 320 and 0 <= y < 240:
                px[x, y] = c

        for tag, v in ops:
            if tag == "R":
                x, y, w, h, c = v
                col = rgb(c)
                for yy in range(y, y + h):
                    for xx in range(x, x + w):
                        put(xx, yy, col)
            elif tag == "L":
                x1, y1, x2, y2, c = v[:5]
                col = rgb(c)
                for xx, yy in bresenham(x1, y1, x2, y2):
                    put(xx, yy, col)
            elif tag == "I":
                x, y, handle = v
                for sx, sy, c in sprites.get(handle, []):
                    if c:
                        put(x + sx, y + sy, rgb(c))
            elif tag == "T":
                x, y, w, align, size, c, text = v
                f = font(size)
                tw = draw.textlength(text, font=f)
                if align == 1:
                    x += (w - tw) / 2
                elif align == 2:
                    x += w - tw
                draw.text((x, y), text, fill=rgb(c), font=f)
        if scale > 1:
            im = im.resize((320 * scale, 240 * scale), Image.NEAREST)
        path = out_dir / f"frame_{number:04d}.png"
        im.save(path)
        print(path)


if __name__ == "__main__":
    main()
