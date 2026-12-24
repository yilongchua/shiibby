#!/usr/bin/env python3
"""shrink-artwork.py <folder>: rewrites every PNG under the folder with a 256-colour palette (about a fifth of the size).

Run by build.sh on the copy inside the app only; the full-quality frames in artwork-h3/ are never touched."""
import os
import sys
from concurrent.futures import ProcessPoolExecutor

from PIL import Image


def shrink(path):
    before = os.path.getsize(path)
    image = Image.open(path)
    if image.mode == "P":
        return before, before
    small = image.convert("RGBA").quantize(256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.FLOYDSTEINBERG)
    small.save(path + ".tmp", format="PNG", optimize=True)
    os.replace(path + ".tmp", path)
    return before, os.path.getsize(path)


if __name__ == "__main__":
    files = [os.path.join(d, f) for d, _, names in os.walk(sys.argv[1]) for f in names if f.endswith(".png")]
    with ProcessPoolExecutor() as pool:
        sizes = list(pool.map(shrink, files, chunksize=16))
    print(f"  {len(files)} pictures: {sum(a for a, _ in sizes) // 1_000_000} MB -> {sum(b for _, b in sizes) // 1_000_000} MB")
