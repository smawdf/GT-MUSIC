
import os
from PIL import Image, ImageDraw, ImageFont

SRC = r"D:/kaifa/gt_listen/shots"
OUT = os.path.join(SRC, "apprhyme_shots.png")
FONT = r"C:/Windows/Fonts/msyh.ttc"

items = [
    ("ar_01.png", "首次启动 · 用户协议"),
    ("ar_02.png", "资料库（无歌单空态）"),
    ("ar_03_search.png", "搜索空态 · 三行操作提示"),
    ("ar_09_searchres.png", "聚合搜索 love（真数据）"),
    ("ar_11_page.png", "播放页 · 无音源占位"),
    ("ar_12_lyric.png", "歌词态（阅读器见无歌词）"),
    ("ar_13_list.png", "待播清单态"),
    ("ar_05_settings2.png", "设置 · 音质/数据/导入音源"),
]

W, H = 380, 760   # cell content size (scaled 720x1280 -> 380x675) + label
scale = 380 / 720
img_h = int(1280 * scale)
LABEL = 40
COLS, ROWS = 4, 2
PAD = 14
TOP = 56
W_cell = W
H_cell = img_h + LABEL

canvas_w = COLS * W_cell + (COLS + 1) * PAD
canvas_h = TOP + ROWS * H_cell + (ROWS + 1) * PAD
canvas = Image.new("RGB", (canvas_w, canvas_h), (18, 18, 20))
d = ImageDraw.Draw(canvas)

f_title = ImageFont.truetype(FONT, 26)
f_label = ImageFont.truetype(FONT, 17)
d.text((PAD, 16), "AppRhyme v1.0.9 (canxin.app.rhyme) 实机 · 雷电 gt2 720x1280", font=f_title, fill=(240, 240, 240))

for i, (fn, label) in enumerate(items):
    p = os.path.join(SRC, fn)
    im = Image.open(p).convert("RGB")
    im = im.resize((W_cell, img_h), Image.LANCZOS)
    r, c = divmod(i, COLS)
    x = PAD + c * (W_cell + PAD)
    y = TOP + PAD + r * (H_cell + PAD)
    canvas.paste(im, (x, y))
    d.rectangle([x, y + img_h, x + W_cell, y + img_h + LABEL], fill=(32, 32, 36))
    d.text((x + 10, y + img_h + 11), label, font=f_label, fill=(225, 225, 228))
    d.rectangle([x, y, x + W_cell - 1, y + img_h + LABEL - 1], outline=(70, 70, 76))

canvas.save(OUT)
print("saved", OUT, canvas.size)
