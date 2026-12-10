#!/usr/bin/env python3
"""Compose App Store (macOS) marketing screenshots at 1440x900 + 1280x800.

Text is drawn on a 3x layer and downsampled for crisp antialiasing; UI panels are
scaled down from their 2x renders so they stay sharp.
"""
import os
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

# 用法: make_shots.py <raw 目录> <输出目录>
RAW = sys.argv[1] if len(sys.argv) > 1 else "build/shots/raw"
OUT = sys.argv[2] if len(sys.argv) > 2 else "build/shots"
os.makedirs(OUT, exist_ok=True)

W, H = 1440, 900
SS = 3  # text supersample factor

FONT_CN = "/System/Library/Fonts/Hiragino Sans GB.ttc"
FONT_EN = "/System/Library/Fonts/SFNS.ttf"


def f(size, weight="w6", latin=False):
    if latin:
        return ImageFont.truetype(FONT_EN, int(size))
    path = FONT_CN
    return ImageFont.truetype(path, int(size), index=2 if weight == "w6" else 0)


def vgrad(size, top, bottom):
    w, h = size
    base = Image.new("RGB", (1, h))
    d = ImageDraw.Draw(base)
    for y in range(h):
        t = y / max(1, h - 1)
        d.point((0, y), fill=tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    return base.resize((w, h), Image.BILINEAR)


def radial_glow(size, center, radius, color, strength=1.0):
    w, h = size
    glow = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(glow)
    cx, cy = center
    steps = 40
    for i in range(steps, 0, -1):
        r = radius * i / steps
        a = int(255 * strength * (1 - i / steps) ** 2.2)
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=a)
    glow = glow.filter(ImageFilter.GaussianBlur(radius * 0.22))
    layer = Image.new("RGBA", (w, h), color + (255,))
    layer.putalpha(glow)
    return layer


def rounded_shadow(img, radius, blur=30, offset=(0, 18), opacity=130, spread=8):
    w, h = img.size
    pad = blur * 2 + spread * 2
    canvas = Image.new("RGBA", (w + pad * 2, h + pad * 2), (0, 0, 0, 0))
    sh = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(sh)
    d.rounded_rectangle(
        [pad + offset[0] - spread, pad + offset[1] - spread,
         pad + w + offset[0] + spread, pad + h + offset[1] + spread],
        radius=radius + spread, fill=(0, 0, 0, opacity))
    sh = sh.filter(ImageFilter.GaussianBlur(blur))
    canvas.alpha_composite(sh)
    canvas.alpha_composite(img, (pad, pad))
    return canvas


def paste_rounded(base, img, xy, radius=26, shadow=True, border=None):
    w, h = img.size
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, w - 1, h - 1], radius=radius, fill=255)
    img = img.copy()
    img.putalpha(ImageChops.multiply(img.getchannel("A"), mask))
    x, y = xy
    if shadow:
        shadowed = rounded_shadow(img, radius)
        pad = (shadowed.size[0] - w) // 2
        base.alpha_composite(shadowed, (x - pad, y - pad))
    else:
        base.alpha_composite(img, (x, y))
    if border:
        blend_draw(base, lambda d: d.rounded_rectangle(
            [x, y, x + w - 1, y + h - 1], radius=radius, outline=border, width=1))
    return base


def blend_draw(base, fn):
    layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
    fn(ImageDraw.Draw(layer))
    base.alpha_composite(layer)
    return base


class Text:
    def __init__(self):
        self.layer = Image.new("RGBA", (W * SS, H * SS), (0, 0, 0, 0))
        self.d = ImageDraw.Draw(self.layer)

    def draw(self, xy, s, size, color, weight="w6", anchor="la", spacing=0, latin=False):
        x, y = xy[0] * SS, xy[1] * SS
        font = f(size * SS, weight, latin=latin)
        if spacing:
            # manual letterspacing
            cx = x
            for ch in s:
                self.d.text((cx, y), ch, font=font, fill=color, anchor=anchor)
                cx += self.d.textlength(ch, font=font) + spacing * SS
            return
        self.d.text((x, y), s, font=font, fill=color, anchor=anchor)

    def compose(self, base):
        layer = self.layer.resize((W, H), Image.LANCZOS)
        base.alpha_composite(layer)
        return base


def dark_bg():
    base = vgrad((W, H), (10, 14, 26), (18, 22, 42)).convert("RGBA")
    base.alpha_composite(radial_glow((W, H), (1180, 110), 620, (88, 116, 255), 0.55))
    base.alpha_composite(radial_glow((W, H), (240, 800), 560, (40, 190, 190), 0.30))
    return base


def light_bg():
    base = vgrad((W, H), (246, 248, 252), (226, 232, 244)).convert("RGBA")
    base.alpha_composite(radial_glow((W, H), (1150, 140), 600, (120, 150, 255), 0.18))
    base.alpha_composite(radial_glow((W, H), (200, 780), 520, (0, 170, 170), 0.10))
    return base


def eyebrow(t, text, xy, color):
    t.draw(xy, text, 15, color, weight="w6", spacing=4, latin=True)


def save(img, name, widths=(1440, 1280)):
    for w in widths:
        h = round(w * 5 / 8)
        out = img.convert("RGB").resize((w, h), Image.LANCZOS)
        p = os.path.join(OUT, f"{name}-{w}x{h}.png")
        out.save(p, "PNG")
        print("wrote", p, out.size)


def shot_panel(out_name, title, sub, bullets, raw, dark=True, accent=(122, 150, 255), light_panel=False):
    base = dark_bg() if dark else light_bg()
    panel = Image.open(os.path.join(RAW, raw)).convert("RGBA")
    ph = 782 if dark else 782
    scale = ph / panel.size[1]
    panel = panel.resize((round(panel.size[0] * scale), ph), Image.LANCZOS)

    px = 1436 - 96 - panel.size[0]
    py = (H - ph) // 2 - 6
    base = paste_rounded(base, panel, (px, py), radius=30,
                         border=(255, 255, 255, 40) if dark else (0, 0, 0, 26))

    t = Text()
    title_col = (255, 255, 255, 245) if dark else (16, 20, 34, 250)
    sub_col = (255, 255, 255, 150) if dark else (40, 48, 70, 170)
    eyebrow(t, "SYSPEEK", (96, 150), accent + (255,))
    t.draw((96, 190), title, 58, title_col)
    t.draw((96, 278), sub, 24, sub_col, weight="w3")
    y = 380
    for b in bullets:
        t.d.ellipse([96 * SS, (y + 10) * SS, (96 + 9) * SS, (y + 19) * SS], fill=accent + (255,))
        t.draw((120, y), b, 21, sub_col, weight="w3")
        y += 46
    save(t.compose(base), out_name)


def shot_status(out_name, title, sub):
    base = dark_bg()
    strip = Image.open(os.path.join(RAW, "asc-status.png")).convert("RGBA")
    scale = 0.9
    strip = strip.resize((round(strip.size[0] * scale), round(strip.size[1] * scale)), Image.LANCZOS)
    base = paste_rounded(base, strip, (96, 382), radius=18,
                         border=(255, 255, 255, 34))

    t = Text()
    eyebrow(t, "MENU BAR", (98, 128), (122, 150, 255, 255))
    t.draw((96, 166), title, 56, (255, 255, 255, 245))
    t.draw((96, 252), sub, 24, (255, 255, 255, 150), weight="w3")

    cards = [
        ("CPU 百分比 · 折线 · 每核柱状", "三种形态任选"),
        ("内存 · 网络上下行", "1 / 2 / 5 秒可调"),
        ("拖拽排序", "顺序即菜单栏顺序"),
    ]
    x, y = 96, 540
    for i, (a, b) in enumerate(cards):
        bx = x + i * 400
        def _card(d, bx=bx, y=y):
            d.rounded_rectangle([bx, y, bx + 367, y + 111], radius=22, fill=(255, 255, 255, 12))
            d.rounded_rectangle([bx, y, bx + 367, y + 111], radius=22,
                                outline=(255, 255, 255, 22), width=1)
        blend_draw(base, _card)
        t.draw((bx + 26, y + 28), a, 18, (255, 255, 255, 228), weight="w6")
        t.draw((bx + 26, y + 62), b, 16, (255, 255, 255, 118), weight="w3")
    save(t.compose(base), out_name)


def main():
    shot_panel("01-overview", "系统状态，抬眼即见",
               "CPU · 内存 · 磁盘 · 网络，全在菜单栏",
               ["菜单栏常驻，不占 Dock、不抢焦点",
                "面板关掉就停止采样，空闲几乎零开销",
                "原生 Swift + AppKit，740 KB，无第三方依赖"],
               "asc-panel-dark.png", dark=True)

    shot_status("02-statusbar", "不打扰，但一直在",
                "六个组件自由组合，数据一眼读完")

    shot_panel("03-settings", "按你的习惯组合",
               "拖拽排序，未启用的组件完全不采样",
               ["「显示区 / 备选区」双向拖拽",
                "刷新间隔 1 / 2 / 5 秒",
                "深色、浅色自动跟随系统"],
               "asc-settings-dark.png", dark=True)

    shot_panel("04-light", "深浅两套，都好看",
               "跟随系统外观，自动切换，不打断视觉",
               ["浅色面板，白天使用更轻松",
                "状态栏模板图固定宽度，数值跳动不抖",
                "macOS 26+ 使用系统 popover 材质"],
               "asc-panel-light.png", dark=False, accent=(64, 110, 220),
               light_panel=True)


if __name__ == "__main__":
    main()
