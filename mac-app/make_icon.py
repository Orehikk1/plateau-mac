#!/usr/bin/env python3
"""
Draws the SL-SS Mac app icon and writes AppIcon.icns.

The mark is what the app is for: a pack's 23 cells, drawn on the vendor's own
Zellen colour ramp — the same ramp the waterfall diagram uses — with the
discharge curve falling across them in the app's accent cyan. One cell is
visibly weaker than the rest, which is the single thing an operator is looking
for when they run this test.

macOS geometry: the art sits inside a squircle inset from the canvas edge, so
it matches the shape of every other icon in the Dock.
"""
import json, os, shutil, subprocess
from PIL import Image, ImageDraw, ImageFilter

S = 1024
PAD = int(S * 0.086)
R = int(S * 0.2237)

ramp = json.load(open('../reference/extracted/vendor_color_ramps.json'))['Zellen']['stops']

def cell_color(pct):
    if pct >= ramp[0][0]:
        return tuple(ramp[0][1:])
    if pct <= ramp[-1][0]:
        return tuple(ramp[-1][1:])
    for a, b in zip(ramp, ramp[1:]):
        if a[0] >= pct >= b[0]:
            span = a[0] - b[0]
            t = 0 if span == 0 else (a[0] - pct) / span
            return tuple(round(a[1 + i] + (b[1 + i] - a[1 + i]) * t) for i in range(3))
    return tuple(ramp[-1][1:])

box = (PAD, PAD, S - PAD, S - PAD)
mask = Image.new('L', (S, S), 0)
ImageDraw.Draw(mask).rounded_rectangle(box, radius=R, fill=255)

# --- body -------------------------------------------------------------
body = Image.new('RGB', (S, S), (16, 18, 22))
bd = ImageDraw.Draw(body)
for i in range(S):
    t = i / (S - 1)
    c = int(34 - 20 * t)
    bd.line([(0, i), (S, i)], fill=(c, c + 3, c + 8))

# --- cells ------------------------------------------------------------
art = Image.new('RGBA', (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(art)

n = 23
L, Rr = int(S * 0.185), int(S * 0.815)
T, B = int(S * 0.285), int(S * 0.755)
gap = (Rr - L) / n * 0.20
cw = (Rr - L - gap * (n - 1)) / n

# A healthy pack part-way through a discharge, with cell 16 breaking down —
# the failure the waterfall exists to show.
for i in range(n):
    x0 = L + i * (cw + gap)
    pct = 88 - 12 * (i / (n - 1))
    if i == 15:
        pct = 26
    elif i in (14, 16):
        pct = 62
    col = cell_color(pct)
    fill_h = (B - T) * (0.30 + 0.70 * max(0.0, min(1.0, (pct - 20) / 80)))
    y0 = B - fill_h
    # unlit remainder
    if y0 - T > S * 0.02:
        d.rounded_rectangle([x0, T, x0 + cw, y0 - S * 0.010],
                            radius=cw * 0.22, fill=(255, 255, 255, 26))
    d.rounded_rectangle([x0, y0, x0 + cw, B], radius=cw * 0.22, fill=col + (255,))

# baseline
d.rounded_rectangle([L, B + S * 0.020, Rr, B + S * 0.034],
                    radius=S * 0.007, fill=(120, 132, 148, 255))

# terminals along the top, so it reads as a pack
ty, th = int(S * 0.205), int(S * 0.040)
step = (Rr - L - S * 0.050) / 6
for i in range(7):
    x = L + S * 0.025 + i * step
    d.rounded_rectangle([x, ty, x + S * 0.045, ty + th],
                        radius=th * 0.34, fill=(158, 168, 182, 255))

# --- discharge curve --------------------------------------------------
pts = []
for i in range(64):
    t = i / 63
    v = 1 - 0.11 * t - 0.89 * (max(0.0, t - 0.70) / 0.30) ** 2.2
    x = L + (Rr - L) * t
    y = T + (B - T) * (1 - v) * 0.80 + S * 0.012
    pts.append((x, y))

glow = Image.new('RGBA', (S, S), (0, 0, 0, 0))
ImageDraw.Draw(glow).line(pts, fill=(61, 219, 217, 150), width=int(S * 0.060), joint='curve')
glow = glow.filter(ImageFilter.GaussianBlur(S * 0.016))
art = Image.alpha_composite(art, glow)
d = ImageDraw.Draw(art)
d.line(pts, fill=(8, 12, 16, 235), width=int(S * 0.044), joint='curve')
d.line(pts, fill=(61, 219, 217, 255), width=int(S * 0.024), joint='curve')
r = S * 0.028
d.ellipse([pts[-1][0] - r, pts[-1][1] - r, pts[-1][0] + r, pts[-1][1] + r],
          fill=(61, 219, 217, 255))

# --- compose ----------------------------------------------------------
icon = Image.new('RGBA', (S, S), (0, 0, 0, 0))
icon.paste(body, (0, 0), mask)
icon = Image.alpha_composite(icon, Image.composite(art, Image.new('RGBA', (S, S), (0, 0, 0, 0)), mask))

# hairline edge, so it separates from a dark Dock
ImageDraw.Draw(icon).rounded_rectangle(box, radius=R, outline=(255, 255, 255, 34), width=3)

icon.save('AppIcon-source.png')

shutil.rmtree('AppIcon.iconset', ignore_errors=True)
os.makedirs('AppIcon.iconset', exist_ok=True)
for size in (16, 32, 128, 256, 512):
    icon.resize((size, size), Image.LANCZOS).save(f'AppIcon.iconset/icon_{size}x{size}.png')
    icon.resize((size * 2, size * 2), Image.LANCZOS).save(f'AppIcon.iconset/icon_{size}x{size}@2x.png')
os.makedirs('build_tmp', exist_ok=True)
subprocess.run(['iconutil', '-c', 'icns', 'AppIcon.iconset', '-o', 'build_tmp/AppIcon.icns'], check=True)
print("wrote build_tmp/AppIcon.icns and AppIcon-source.png")
