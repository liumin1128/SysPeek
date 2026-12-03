#!/usr/bin/env python3
"""生成 SysPeek 应用图标（1024 源图 + .icns）。"""
import math
import os
import shutil
import subprocess

from PIL import Image, ImageDraw

S = 1024
OUT = os.path.dirname(os.path.abspath(__file__))
ICONSET = os.path.join(OUT, "AppIcon.iconset")

def lerp(a, b, t):
    return tuple(int(a[i] * (1 - t) + b[i] * t) for i in range(3))

def build_master():
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    top = (92, 138, 255)
    bottom = (103, 78, 232)
    gradient = Image.new("RGBA", (1, S))
    for y in range(S):
        t = y / (S - 1)
        t = t * t * (3 - 2 * t)
        gradient.putpixel((0, y), lerp(top, bottom, t) + (255,))
    gradient = gradient.resize((S, S), Image.Resampling.BILINEAR)

    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, S - 1, S - 1], radius=232, fill=255)
    img.paste(gradient, (0, 0), mask)

    draw = ImageDraw.Draw(img)
    draw.rounded_rectangle([7, 7, S - 8, S - 8], radius=226, outline=(255, 255, 255, 42), width=5)

    cx, cy = S * 0.5, S * 0.555
    r = S * 0.285
    width = int(S * 0.072)
    draw.arc([cx - r, cy - r, cx + r, cy + r], 145, 395, fill=(255, 255, 255, 255), width=width)

    # 刻度点
    for angle in (145, 228, 311, 395):
        a = math.radians(angle)
        x = cx + math.cos(a) * (r + S * 0.055)
        y = cy + math.sin(a) * (r + S * 0.055)
        rad = S * 0.014
        draw.ellipse([x - rad, y - rad, x + rad, y + rad], fill=(255, 255, 255, 170))

    # 指针
    angle = math.radians(321)
    length = r * 0.76
    x = cx + math.cos(angle) * length
    y = cy + math.sin(angle) * length
    needle_width = int(S * 0.052)
    draw.line([cx, cy, x, y], fill=(255, 255, 255, 255), width=needle_width)
    for px, py in ((cx, cy), (x, y)):
        rad = needle_width / 2
        draw.ellipse([px - rad, py - rad, px + rad, py + rad], fill=(255, 255, 255, 255))

    rad = S * 0.062
    draw.ellipse([cx - rad, cy - rad, cx + rad, cy + rad], fill=(255, 255, 255, 255))
    rad = S * 0.027
    draw.ellipse([cx - rad, cy - rad, cx + rad, cy + rad], fill=(96, 104, 240, 255))

    # 底部迷你折线，暗示“实时曲线”
    points = []
    base_y = S * 0.80
    for i in range(9):
        t = i / 8
        px = S * (0.30 + 0.40 * t)
        py = base_y - math.sin(t * math.pi * 2.1) * S * 0.032
        points.append((px, py))
    draw.line(points, fill=(255, 255, 255, 205), width=int(S * 0.021), joint="curve")
    return img

def main():
    master = build_master()
    master.save(os.path.join(OUT, "icon-1024.png"))
    master.resize((256, 256), Image.Resampling.LANCZOS).save(os.path.join(OUT, "icon-256.png"))

    if os.path.isdir(ICONSET):
        shutil.rmtree(ICONSET)
    os.makedirs(ICONSET)
    sizes = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
    for size, scale in sizes:
        px = size * scale
        name = f"icon_{size}x{size}{'@2x' if scale == 2 else ''}.png"
        master.resize((px, px), Image.Resampling.LANCZOS).save(os.path.join(ICONSET, name))

    subprocess.run(["iconutil", "-c", "icns", ICONSET, "-o", os.path.join(OUT, "AppIcon.icns")], check=True)
    shutil.rmtree(ICONSET)
    print("icon generated:", os.path.join(OUT, "AppIcon.icns"))

if __name__ == "__main__":
    main()
