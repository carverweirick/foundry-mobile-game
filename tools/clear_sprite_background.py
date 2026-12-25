#!/usr/bin/env python3
"""Makes a sprite's flat light background transparent.

Flood-fills from every border pixel through near-white pixels (each channel
>= --threshold) and sets those to alpha 0; light pixels enclosed by the
outline (eyes, highlights) are kept. Size and position are unchanged, so the
sprite's scale and anchor in the game stay the same.

Usage: tools/clear_sprite_background.py in.png [out.png] [--threshold 170]
"""
import argparse
from collections import deque

from PIL import Image


def clear(path_in: str, path_out: str, threshold: int) -> int:
    im = Image.open(path_in).convert("RGBA")
    w, h = im.size
    px = im.load()
    seen = bytearray(w * h)
    queue = deque()

    def light(x: int, y: int) -> bool:
        r, g, b, a = px[x, y]
        return a > 0 and min(r, g, b) >= threshold

    for x in range(w):
        queue.extend(((x, 0), (x, h - 1)))
    for y in range(h):
        queue.extend(((0, y), (w - 1, y)))
    cleared = 0
    while queue:
        x, y = queue.popleft()
        i = y * w + x
        if seen[i]:
            continue
        seen[i] = 1
        if not light(x, y):
            continue
        px[x, y] = (0, 0, 0, 0)
        cleared += 1
        for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if 0 <= nx < w and 0 <= ny < h and not seen[ny * w + nx]:
                queue.append((nx, ny))
    im.save(path_out)
    return cleared


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("path_in")
    p.add_argument("path_out", nargs="?")
    p.add_argument("--threshold", type=int, default=170)
    a = p.parse_args()
    n = clear(a.path_in, a.path_out or a.path_in, a.threshold)
    print(f"cleared {n} background pixels")
