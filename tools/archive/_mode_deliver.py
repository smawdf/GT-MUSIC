# -*- coding: utf-8 -*-
"""把「内容模式」这一轮的实拍拼成一张交付图：2 列 2 行，每格上方一条标题。
用法： python tools/_mode_deliver.py
"""
from PIL import Image, ImageDraw, ImageFont

W = 374          # 720 * 0.52
BAR = 40
GAP = 18
PAD = 22
FONT = "C:/Windows/Fonts/msyh.ttc"

ITEMS = [
    ("shots/mode_settings_top.png", "设置 · 内容模式（第一张卡）"),
    ("shots/mode_music_search.png", "搜索 · 音乐模式：按曲风"),
    ("shots/mode_book_search.png", "搜索 · 听书模式：按题材"),
    ("shots/mode_music_results.png", "音乐模式点「民谣」→ 歌曲（10）"),
]

imgs = []
for path, label in ITEMS:
    im = Image.open(path).convert("RGB")
    h = round(im.height * W / im.width)
    imgs.append((im.resize((W, h), Image.LANCZOS), label))

cell_h = max(im.height for im, _ in imgs) + BAR
cols, rows = 2, 2
CW = PAD * 2 + cols * W + (cols - 1) * GAP
CH = PAD * 2 + rows * cell_h + (rows - 1) * GAP
canvas = Image.new("RGB", (CW, CH), "#111112")
draw = ImageDraw.Draw(canvas)
title_font = ImageFont.truetype(FONT, 21)

for i, (im, label) in enumerate(imgs):
    cx = PAD + (i % cols) * (W + GAP)
    cy = PAD + (i // cols) * (cell_h + GAP)
    draw.rectangle([cx, cy, cx + W, cy + BAR - 6], fill="#1F2024")
    tw = draw.textlength(label, font=title_font)
    draw.text((cx + (W - tw) / 2, cy + 9), label, font=title_font, fill="#F2F2F7")
    canvas.paste(im, (cx, cy + BAR))

canvas.save("shots/mode_deliver.png")
print("shots/mode_deliver.png", canvas.size)
