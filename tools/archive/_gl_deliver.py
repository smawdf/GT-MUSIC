# -*- coding: utf-8 -*-
"""底栏玻璃透明度：MeiloX 参照 vs 我们旧/新（浅色）+ 新（深色）。"""
from PIL import Image, ImageDraw, ImageFont

ROWS = [
    ("MeiloX  (com.ljyh.mei)", "container #F8F8FA a0.40  ·  blur 2dp  ·  glassColor 0", "D:/kaifa/gt_listen/shots/mx_01_launch.png"),
    ("GT Listen  OLD  20261029-1152", "glassColor 白 a18%  ·  blur 14dp  ·  saturation 1.1", "D:/kaifa/gt_listen/shots/dx_04_light2.png"),
    ("GT Listen  NEW  20261029-1242", "glassColor 0  ·  blur 2dp  ·  saturation 1.4", "D:/kaifa/gt_listen/shots/gl_01_light_home.png"),
    ("GT Listen  NEW  深色", "同一套参数（深色 fills: #999999 a0.17 Luminosity）", "D:/kaifa/gt_listen/shots/gl_02_dark_home.png"),
]
Y0, Y1 = 1108, 1280
SCALE = 1.55
PAD = 18
LABEL_H = 46
W = int(720 * SCALE)

font_b = ImageFont.truetype("C:/Windows/Fonts/msyhbd.ttc", 22)
font_s = ImageFont.truetype("C:/Windows/Fonts/msyh.ttc", 17)

row_h = LABEL_H + int((Y1 - Y0) * SCALE)
out = Image.new("RGB", (W + PAD * 2, PAD + len(ROWS) * (row_h + PAD)), (250, 250, 252))
d = ImageDraw.Draw(out)
y = PAD
for title, sub, path in ROWS:
    im = Image.open(path).convert("RGB").crop((0, Y0, 720, Y1))
    im = im.resize((W, int((Y1 - Y0) * SCALE)), Image.LANCZOS)
    d.text((PAD, y), title, fill=(20, 20, 24), font=font_b)
    d.text((PAD + 8 + d.textlength(title, font=font_b), y + 4), sub, fill=(120, 120, 128), font=font_s)
    out.paste(im, (PAD, y + LABEL_H))
    d.rectangle([PAD - 1, y + LABEL_H - 1, PAD + W, y + LABEL_H + im.height], outline=(226, 226, 232))
    y += row_h + PAD
out.save("D:/kaifa/gt_listen/shots/gl_deliver.png")
print(out.size)
