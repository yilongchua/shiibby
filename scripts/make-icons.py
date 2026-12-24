#!/usr/bin/env python3
"""Draw the shiibby icons (own vector art, no third-party artwork).

  assets/icons/AppIcon.icns          app icon (Finder / Launchpad / Cmd-Tab)
  assets/icons/MenuBarIcon.png       18x18 template glyph (+ @2x)

Needs Pillow and macOS iconutil. Run:  python3 scripts/make-icons.py
"""
import os, shutil, subprocess, tempfile
from PIL import Image, ImageDraw

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "icons")
SS = 4  # supersampling

def P(pts, s, ox=0, oy=0):
    return [(ox + x * s, oy + y * s) for x, y in pts]

def mirror(pts):
    return [(100 - x, y) for x, y in pts]

EAR_L = [(14, 50), (15, 10), (46, 31)]
EAR_IN_L = [(21, 44), (22, 22), (38, 33)]

def head(d, s, ox, oy, fur, inner, cheek, dark, cut=None, mouth=True):
    """Shiba head in a 100x100 box scaled by s. cut=colour -> draw features as cut-outs."""
    for ear in (EAR_L, mirror(EAR_L)):
        d.polygon(P(ear, s, ox, oy), fill=fur)
    d.ellipse([ox + 14 * s, oy + 28 * s, ox + 86 * s, oy + 88 * s], fill=fur)
    if inner:
        for ear in (EAR_IN_L, mirror(EAR_IN_L)):
            d.polygon(P(ear, s, ox, oy), fill=inner)
    if cheek:  # cream muzzle + cheeks
        d.ellipse([ox + 22 * s, oy + 56 * s, ox + 52 * s, oy + 86 * s], fill=cheek)
        d.ellipse([ox + 48 * s, oy + 56 * s, ox + 78 * s, oy + 86 * s], fill=cheek)
        d.ellipse([ox + 34 * s, oy + 52 * s, ox + 66 * s, oy + 84 * s], fill=cheek)
    f = cut or dark
    for ex in (36, 64):
        d.ellipse([ox + (ex - 4.5) * s, oy + (50 - 4.5) * s, ox + (ex + 4.5) * s, oy + (50 + 4.5) * s], fill=f)
    d.ellipse([ox + 43 * s, oy + 62 * s, ox + 57 * s, oy + 71 * s], fill=f)  # nose
    if not mouth:
        return
    d.line(P([(50, 70), (50, 76)], s, ox, oy), fill=f, width=max(1, int(2.2 * s)))
    d.arc([ox + 38 * s, oy + 70 * s, ox + 50 * s, oy + 82 * s], 0, 180, fill=f, width=max(1, int(2.2 * s)))
    d.arc([ox + 50 * s, oy + 70 * s, ox + 62 * s, oy + 82 * s], 0, 180, fill=f, width=max(1, int(2.2 * s)))

def menubar(px):
    big = px * SS
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    mask = Image.new("L", (big, big), 0)
    d = ImageDraw.Draw(mask)
    s = big / 100 * 0.94
    off = big * 0.03
    head(d, s, off, off + big * 0.02, 255, None, None, 0, cut=0, mouth=False)
    # head() paints the silhouette then features with fill 0 -> cut-outs
    img.putalpha(mask)
    img.paste((0, 0, 0, 255), mask=mask)
    return img.resize((px, px), Image.LANCZOS)

def appicon(px=1024):
    big = px * 2
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    # macOS icon grid: art occupies ~80% of canvas, corner radius ~22.5% of that
    m = int(big * 0.098); size = big - 2 * m; r = int(size * 0.225)
    grad = Image.new("RGBA", (big, big))
    gd = ImageDraw.Draw(grad)
    top, bot = (255, 226, 178), (255, 183, 122)
    for y in range(big):
        t = y / big
        gd.line([(0, y), (big, y)], fill=tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3)) + (255,))
    tile = Image.new("L", (big, big), 0)
    ImageDraw.Draw(tile).rounded_rectangle([m, m, big - m, big - m], r, fill=255)
    img.paste(grad, mask=tile)
    d = ImageDraw.Draw(img)
    s = size / 100 * 0.78
    ox = m + (size - 100 * s) / 2; oy = m + (size - 100 * s) / 2 + size * 0.03
    # soft shadow under head
    sh = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    ImageDraw.Draw(sh).ellipse([ox + 20 * s, oy + 84 * s, ox + 80 * s, oy + 94 * s], fill=(120, 60, 10, 70))
    img.alpha_composite(sh)
    head(ImageDraw.Draw(img), s, ox, oy, fur=(232, 146, 58, 255), inner=(250, 190, 150, 255),
         cheek=(255, 244, 226, 255), dark=(58, 36, 24, 255))
    return img.resize((px, px), Image.LANCZOS)

def main():
    os.makedirs(OUT, exist_ok=True)
    menubar(18).save(os.path.join(OUT, "MenuBarIcon.png"))
    menubar(36).save(os.path.join(OUT, "MenuBarIcon@2x.png"))
    icon = appicon(1024)
    icon.save(os.path.join(OUT, "AppIcon-1024.png"))
    with tempfile.TemporaryDirectory() as t:
        iset = os.path.join(t, "AppIcon.iconset"); os.makedirs(iset)
        for base in (16, 32, 128, 256, 512):
            icon.resize((base, base), Image.LANCZOS).save(os.path.join(iset, f"icon_{base}x{base}.png"))
            icon.resize((base * 2, base * 2), Image.LANCZOS).save(os.path.join(iset, f"icon_{base}x{base}@2x.png"))
        subprocess.run(["iconutil", "-c", "icns", iset, "-o", os.path.join(OUT, "AppIcon.icns")], check=True)
    print("✓ icons written to", os.path.normpath(OUT))

main()
