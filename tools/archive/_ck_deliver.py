# -*- coding: utf-8 -*-
"""底栏两态交付图：浅/深 × 普通/紧凑，四宫格。"""
from PIL import Image, ImageDraw, ImageFont

ITEMS = [
    ("shots/ck_14_light_expanded.png", "浅色 · 普通态", "药丸 60 高满宽 · 四格 + 搜索"),
    ("shots/ck_20_midcollapse.png", "浅色 · 下翻后", "药丸 44×44 · 只剩当前 Tab"),
    ("shots/ck_11_dark_expanded.png", "深色 · 普通态", "同一套几何，只换叠色与文字色"),
    ("shots/ck_12_dark_compact.png", "深色 · 下翻后", "点这颗圆 → 立刻展开回去"),
]
SCALE = 0.62
PAD = 26
GAP = 22
LABEL_H = 60

font_path = "C:/Windows/Fonts/msyh.ttc"
f_title = ImageFont.truetype(font_path, 21)
f_sub = ImageFont.truetype(font_path, 15)

imgs = []
for p, _t, _s in ITEMS:
    im = Image.open(p).convert("RGB")
    w = int(im.width * SCALE)
    h = int(im.height * SCALE)
    imgs.append(im.resize((w, h), Image.LANCZOS))

cw, ch = imgs[0].size
W = PAD * 2 + cw * 2 + GAP
H = PAD * 2 + (LABEL_H + ch) * 2 + GAP
canvas = Image.new("RGB", (W, H), (247, 247, 249))
d = ImageDraw.Draw(canvas)

for i, ((_, title, sub), im) in enumerate(zip(ITEMS, imgs)):
    col = i % 2
    row = i // 2
    x = PAD + col * (cw + GAP)
    y = PAD + row * (LABEL_H + ch + GAP)
    d.text((x + 2, y - 2), title, font=f_title, fill=(20, 20, 22))
    d.text((x + 2, y + 27), sub, font=f_sub, fill=(110, 112, 118))
    canvas.paste(im, (x, y + LABEL_H))
    d.rectangle([x, y + LABEL_H, x + cw - 1, y + LABEL_H + ch - 1],
                outline=(214, 214, 220))

canvas.save("shots/ck_deliver.png")
print("shots/ck_deliver.png", canvas.size)
