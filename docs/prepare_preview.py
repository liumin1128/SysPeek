#!/usr/bin/env python3
"""把 --render-preview 输出的原始面板图，加工成带圆角与投影的文档图。"""
import os

from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
RADIUS = 24          # 2x 图上的圆角
PAD = 44
SHADOW_ALPHA = 110


def polish(raw_path: str, out_path: str, dark: bool) -> None:
    im = Image.open(raw_path).convert("RGBA")
    w, h = im.size

    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, w - 1, h - 1], radius=RADIUS, fill=255)
    im.putalpha(mask)

    canvas = Image.new("RGBA", (w + PAD * 2, h + PAD * 2), (0, 0, 0, 0))
    shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        [PAD, PAD + 10, PAD + w, PAD + h + 10], radius=RADIUS, fill=(0, 0, 0, SHADOW_ALPHA)
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(22))
    canvas.alpha_composite(shadow)
    canvas.alpha_composite(im, (PAD, PAD))

    border = (255, 255, 255, 46) if dark else (0, 0, 0, 32)
    ImageDraw.Draw(canvas).rounded_rectangle(
        [PAD, PAD, PAD + w - 1, PAD + h - 1], radius=RADIUS, outline=border, width=2
    )
    canvas.save(out_path)
    print("wrote", out_path, canvas.size)


def main() -> None:
    polish(os.path.join(HERE, "raw/preview-dark.png"), os.path.join(HERE, "preview-dark.png"), True)
    polish(os.path.join(HERE, "raw/preview-light.png"), os.path.join(HERE, "preview-light.png"), False)


if __name__ == "__main__":
    main()
