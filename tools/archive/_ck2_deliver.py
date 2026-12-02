"""底栏两态交付图：浅/深 x 普通/紧凑，外加两条紧凑态 2x 放大。

用法：
  python tools/_ck2_deliver.py
"""
from __future__ import annotations

import os

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHOTS = os.path.join(ROOT, "shots")
FONT = "C:/Windows/Fonts/msyh.ttc"

CROP = (0, 1000, 720, 1265)
ZOOM_CROP = (0, 1140, 720, 1255)

ITEMS = [
    ("ck2_10_light_normal.png", "浅色 · 普通（迷你条独占一行 + 满宽四格）", "light"),
    ("ck2_11_light_compact.png", "浅色 · 紧凑（圆 + 迷你条 + 搜索圆 同一行）", "light"),
    ("ck2_40_dark_normal.png", "深色 · 普通", "dark"),
    ("ck2_41_dark_compact.png", "深色 · 紧凑", "dark"),
]

COL_W = 540
GAP = 16
LABEL_H = 46



def label(text: str, dark: bool) -> Image.Image:
    bar = Image.new("RGB", (COL_W, LABEL_H), (28, 28, 30) if not dark else (16, 16, 18))
    d = ImageDraw.Draw(bar)
    f = ImageFont.truetype(FONT, 22)
    d.text((14, 10), text, font=f, fill=(246, 246, 248))
    return bar


def cell(name: str, text: str, tone: str) -> Image.Image:
    im = Image.open(os.path.join(SHOTS, name)).convert("RGB").crop(CROP)
    h = round(im.height * COL_W / im.width)
    im = im.resize((COL_W, h), Image.LANCZOS)
    dark = tone == "dark"
    bar = label(text, dark)
    out = Image.new("RGB", (COL_W, LABEL_H + h), (10, 10, 12))
    out.paste(bar, (0, 0))
    out.paste(im, (0, LABEL_H))
    d = ImageDraw.Draw(out)
    d.rectangle([0, 0, COL_W - 1, LABEL_H + h - 1], outline=(60, 60, 66))
    return out


def zoom_strip(name: str, text: str, width: int) -> Image.Image:
    im = Image.open(os.path.join(SHOTS, name)).convert("RGB").crop(ZOOM_CROP)
    w = width
    h = round(im.height * w / im.width)
    im = im.resize((w, h), Image.LANCZOS)
    out = Image.new("RGB", (w, LABEL_H + h), (10, 10, 12))
    out.paste(label(text, False), (0, 0))
    out.paste(im, (0, LABEL_H))
    ImageDraw.Draw(out).rectangle([0, 0, w - 1, LABEL_H + h - 1], outline=(60, 60, 66))
    return out


def main() -> None:
    cells = [cell(*it) for it in ITEMS]
    ch = cells[0].height
    grid_w = COL_W * 2 + GAP
    grid_h = ch * 2 + GAP
    grid = Image.new("RGB", (grid_w, grid_h), (10, 10, 12))
    for i, c in enumerate(cells):
        grid.paste(c, ((i % 2) * (COL_W + GAP), (i // 2) * (ch + GAP)))

    strips = [
        zoom_strip("ck2_11_light_compact.png", "紧凑态放大（浅）", grid_w),
        zoom_strip("ck2_41_dark_compact.png", "紧凑态放大（深）", grid_w),
    ]
    pad = 20
    out_w = grid_w + pad * 2
    out_h = pad + grid_h + pad + sum(s.height for s in strips) + 12 + pad
    out = Image.new("RGB", (out_w, out_h), (8, 8, 10))
    out.paste(grid, (pad, pad))
    y = pad + grid_h + pad
    for s in strips:
        out.paste(s, (pad, y))
        y += s.height + 12

    dst = os.path.join(SHOTS, "ck2_deliver.png")
    out.save(dst)
    print(dst, out.size)


if __name__ == "__main__":
    main()
