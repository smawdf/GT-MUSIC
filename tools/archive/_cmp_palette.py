# -*- coding: utf-8 -*-
"""合成 GT Listen / GT Music 播放页取色对比图。"""
from PIL import Image, ImageDraw, ImageFont

ROOT = "D:/kaifa/gt_listen/"
ITEMS = [
    ("GT Listen \u00b7 \u76d7\u5893\u7b14\u8bb0", "shots/gt2_listen_play_02.png"),
    ("GT Listen \u00b7 \u4e71\u4e16\u67ad\u96c4", "shots/gt2_listen_book2.png"),
    ("GT Music \u00b7 The Cure", "shots/sollin_player.png"),
    ("GT Music \u00b7 Watson", "shots/sollin_player_cyan.png"),
]

def bg_mean(im):
    w, h = im.size
    px = im.convert("RGB").load()
    acc = [0, 0, 0]
    n = 0
    for x0, x1 in ((int(w * 0.02), int(w * 0.09)), (int(w * 0.91), int(w * 0.98))):
        for y in range(int(h * 0.25), int(h * 0.88), 3):
            for x in range(x0, x1, 2):
                r, g, b = px[x, y]
                acc[0] += r; acc[1] += g; acc[2] += b
                n += 1
    return tuple(v // n for v in acc)

CELL_W = 340
LABEL_H = 38
FONT = ImageFont.truetype("C:/Windows/Fonts/msyh.ttc", 16)

cells = []
for label, rel in ITEMS:
    im = Image.open(ROOT + rel).convert("RGB")
    color = bg_mean(im)
    thumb = im.resize((CELL_W, int(im.height * CELL_W / im.width)), Image.LANCZOS)
    cells.append((label, thumb, color))

cell_h = max(c[1].height for c in cells) + LABEL_H
pad = 14
W = pad + (CELL_W + pad) * 2
H = pad + (cell_h + pad) * 2
canvas = Image.new("RGB", (W, H), (16, 17, 21))
draw = ImageDraw.Draw(canvas)

for i, (label, thumb, color) in enumerate(cells):
    cx = pad + (i % 2) * (CELL_W + pad)
    cy = pad + (i // 2) * (cell_h + pad)
    draw.rectangle([cx, cy, cx + CELL_W, cy + LABEL_H - 8], fill=color)
    txt = "%s   #%02X%02X%02X" % (label, color[0], color[1], color[2])
    tw = draw.textlength(txt, font=FONT)
    draw.text((cx + (CELL_W - tw) / 2, cy + 6), txt, font=FONT,
              fill=(255, 255, 255) if sum(color) < 380 else (20, 20, 20))
    canvas.paste(thumb, (cx, cy + LABEL_H))

canvas.save(ROOT + "shots/compare_bgcolor.png")
print("saved", canvas.size)
