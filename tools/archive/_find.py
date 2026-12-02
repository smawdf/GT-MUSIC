# -*- coding: utf-8 -*-
"""在 720x1280 截图里找模板位置：_find.py <截图> <模板> [缩放]

输出: "<score> <cx> <cy>"，坐标按原图。score = 1 - 平均绝对差(归一化)。
"""
import sys
from PIL import Image, ImageChops, ImageStat

def load(p, ds):
    im = Image.open(p).convert("L")
    w, h = im.size
    return im.resize((w // ds, h // ds), Image.BILINEAR)

def find(img, tpl, ds=4, band=None):
    a = load(img, ds); b = load(tpl, ds)
    W, H = a.size; tw, th = b.size
    best = (-1, 0, 0)
    y0, y1 = (0, H - th) if band is None else (max(0, band[0] // ds), min(H - th, band[1] // ds))
    for y in range(y0, y1 + 1, 1):
        for x in range(0, W - tw + 1, 2):
            crop = a.crop((x, y, x + tw, y + th))
            diff = ImageChops.difference(crop, b)
            m = sum(ImageStat.Stat(diff).mean) / 255.0
            score = 1.0 - m
            if score > best[0]:
                best = (score, x, y)
    return best[0], (best[1] + tw // 2) * ds, (best[2] + th // 2) * ds

if __name__ == "__main__":
    img, tpl = sys.argv[1], sys.argv[2]
    band = None
    if len(sys.argv) > 3 and sys.argv[3] != "-":
        band = tuple(int(v) for v in sys.argv[3].split(","))
    s, cx, cy = find(img, tpl, band=band)
    print("%.3f %d %d" % (s, cx, cy))
