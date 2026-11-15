#!/usr/bin/env python3
"""Builds the Android launcher icons from the existing INAIVO logo. Nothing is redrawn.

Source: apps/web/public/brand/inaivo-logo-512.png, the same logo as assets/brand/inaivo-logo.png at higher resolution
(the in-app copy is only 128 px, too small to be sharp on a phone home screen).
  * ic_launcher.png (older phones, no adaptive icons): the whole logo tile, resized only.
  * ic_launcher_foreground.png (adaptive icon layer): the bag artwork lifted off the logo's own tile, scaled into the
    adaptive safe zone, so the phone's mask shape (circle, squircle...) does not show a tile inside a tile.
  * The adaptive background is plain white, the colour of the logo tile.
Usage: python3 tool/make_android_icons.py   (needs Pillow)
"""
from pathlib import Path
from PIL import Image

root = Path(__file__).resolve().parents[1]
src = Image.open(root.parent / 'web/public/brand/inaivo-logo-512.png').convert('RGBA')
res = root / 'android/app/src/main/res'

# bounding box of the artwork inside the tile (ignore the tile's own pale border and corners)
inner = src.crop((40, 40, 472, 472))
mask = Image.eval(inner.convert('L'), lambda v: 255 if v < 235 else 0)
l, t, r, b = mask.getbbox()
art = inner.crop((l, t, r, b))
# The tile's own pale background must not show as a faint box on the adaptive icon's white background:
# pixels that are (almost) white become transparent; the artwork's colours are untouched.
lo = art.convert('RGB').point(lambda v: v)  # keep RGB as is
alpha = Image.eval(Image.merge('L', (min(art.convert('RGB').split(), key=lambda c: c.getextrema()[0]),)) if False else art.convert('L'),
                   lambda v: v)
px = art.load()
for y in range(art.height):
    for x in range(art.width):
        rr, gg, bb, aa = px[x, y]
        m = min(rr, gg, bb)
        k = 1.0 if m <= 225 else max(0.0, (250 - m) / 25.0)
        px[x, y] = (rr, gg, bb, int(aa * k))

legacy = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}
for d, px in legacy.items():
    (res / f'mipmap-{d}').mkdir(parents=True, exist_ok=True)
    src.resize((px, px), Image.LANCZOS).save(res / f'mipmap-{d}/ic_launcher.png')

adaptive = {'mdpi': 108, 'hdpi': 162, 'xhdpi': 216, 'xxhdpi': 324, 'xxxhdpi': 432}
for d, px in adaptive.items():
    canvas = Image.new('RGBA', (px, px), (0, 0, 0, 0))
    scale = (px * 0.56) / max(art.size)            # 56 % of the layer; the safe zone is 61 %
    a = art.resize((round(art.width * scale), round(art.height * scale)), Image.LANCZOS)
    canvas.paste(a, ((px - a.width) // 2, (px - a.height) // 2), a)
    canvas.save(res / f'mipmap-{d}/ic_launcher_foreground.png')

(res / 'mipmap-anydpi-v26').mkdir(exist_ok=True)
for name in ('ic_launcher', 'ic_launcher_round'):
    (res / f'mipmap-anydpi-v26/{name}.xml').write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        '</adaptive-icon>\n')
print('artwork bbox', (l, t, r, b), 'icons written to', res)
