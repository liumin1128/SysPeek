#!/usr/bin/env python3
"""把 --render-preview / --render-settings 的输出加工成带圆角与投影的文档图。"""
import os

from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))


def polish(raw_path: str, out_path: str, dark: bool, radius: int = 24, pad: int = 44) -> None:
    im = Image.open(raw_path).convert("RGBA")
    w, h = im.size

    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, w - 1, h - 1], radius=radius, fill=255)
    im.putalpha(mask)

    canvas = Image.new("RGBA", (w + pad * 2, h + pad * 2), (0, 0, 0, 0))
    shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        [pad, pad + 10, pad + w, pad + h + 10], radius=radius, fill=(0, 0, 0, 110)
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(22))
    canvas.alpha_composite(shadow)
    canvas.alpha_composite(im, (pad, pad))

    border = (255, 255, 255, 46) if dark else (0, 0, 0, 32)
    ImageDraw.Draw(canvas).rounded_rectangle(
        [pad, pad, pad + w - 1, pad + h - 1], radius=radius, outline=border, width=2
    )
    canvas.save(out_path)
    print("wrote", out_path, canvas.size)


def main() -> None:
    polish(os.path.join(HERE, "raw/preview-dark.png"), os.path.join(HERE, "preview-dark.png"), True)
    polish(os.path.join(HERE, "raw/preview-light.png"), os.path.join(HERE, "preview-light.png"), False)
    polish(
        os.path.join(HERE, "raw/preview-dark-expanded.png"),
        os.path.join(HERE, "preview-expanded-dark.png"),
        True,
    )
    polish(
        os.path.join(HERE, "raw/settings-dark.png"),
        os.path.join(HERE, "settings-dark.png"),
        True,
        radius=18,
    )
    polish(
        os.path.join(HERE, "raw/settings-light.png"),
        os.path.join(HERE, "settings-light.png"),
        False,
        radius=18,
    )
    polish(
        os.path.join(HERE, "raw/settings-mixed-dark.png"),
        os.path.join(HERE, "settings-drag.png"),
        True,
        radius=18,
    )
    polish(
        os.path.join(HERE, "raw/status.png"),
        os.path.join(HERE, "status-preview.png"),
        True,
        radius=20,
        pad=26,
    )


if __name__ == "__main__":
    main()
