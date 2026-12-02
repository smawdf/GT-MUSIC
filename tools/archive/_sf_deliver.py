# -*- coding: utf-8 -*-
"""设置页「内容与功能」交付图：2 行 x 4 列，每格一张 720x1280 实拍 + 标签条。"""
from PIL import Image, ImageDraw, ImageFont

FONT = "C:/Windows/Fonts/msyh.ttc"
S = 0.5
W, H = int(720 * S), int(1280 * S)
LABEL = 42
PAD = 14

ITEMS = [
    ("shots/sf_30_settings_dark.png", "设置目录：六组（深色）"),
    ("shots/sf_26_settings_light.png", "设置目录：六组（浅色）"),
    ("shots/sf_03_playback.png", "播放与歌词：两卡六项"),
    ("shots/sf_27_download_light.png", "下载与缓存：预加载 + 占用"),
    ("shots/sf_31_data_dark.png", "数据与存储：三张卡（深色）"),
    ("shots/sf_28_data_light.png", "数据与存储：三张卡（浅色）"),
    ("shots/sf_08_lyrics_big.png", "歌词字号=大：当前行放大"),
    ("shots/sf_14_copy_toast.png", "复制诊断信息：已复制"),
]

cols = 4
rows = (len(ITEMS) + cols - 1) // cols
cw, ch = W, H + LABEL
out = Image.new("RGB", (cols * cw + PAD * (cols + 1), rows * ch + PAD * (rows + 1)), (24, 24, 26))
draw = ImageDraw.Draw(out)
font = ImageFont.truetype(FONT, 22)

for i, (path, label) in enumerate(ITEMS):
    im = Image.open(path).convert("RGB").resize((W, H), Image.LANCZOS)
    c, r = i % cols, i // cols
    x = PAD + c * (cw + PAD)
    y = PAD + r * (ch + PAD)
    draw.rectangle([x, y, x + cw, y + ch], fill=(38, 38, 42))
    out.paste(im, (x, y))
    draw.text((x + 10, y + H + 9), label, fill=(235, 235, 240), font=font)

out.save("shots/sf_deliver.png")
print("shots/sf_deliver.png", out.size)
