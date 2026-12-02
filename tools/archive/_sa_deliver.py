"""设置页对齐交付图：改前/改后（浅）+ 改后深色，标出 62dp 文字左缘。"""
from PIL import Image, ImageDraw, ImageFont

FONT = "C:/Windows/Fonts/msyh.ttc"
OUT = "shots/sa_deliver.png"

BOX = (30, 300, 690, 770)          # 同一块区域：内容模式卡 + 账号 + 播放
BOX_DARK = (30, 140, 690, 610)     # 深色：外观页那张，卡片更靠上
SCALE = 1.4
LINE_X = 158                       # 62dp 文字左缘（原图坐标）


def cell(path, box, label, sub, line=True):
    im = Image.open(path).convert("RGB").crop(box)
    w, h = im.size
    im = im.resize((int(w * SCALE), int(h * SCALE)), Image.LANCZOS)
    if line:
        d = ImageDraw.Draw(im)
        x = int((LINE_X - box[0]) * SCALE)
        for y in range(0, im.size[1], 14):
            d.line([(x, y), (x, min(y + 7, im.size[1]))], fill=(255, 60, 90), width=2)
    return im, label, sub


def label_bar(width, title, sub):
    bar = Image.new("RGB", (width, 64), (24, 26, 31))
    d = ImageDraw.Draw(bar)
    f1 = ImageFont.truetype(FONT, 21)
    f2 = ImageFont.truetype(FONT, 14)
    d.text((14, 7), title, font=f1, fill=(255, 255, 255))
    d.text((14, 38), sub, font=f2, fill=(155, 160, 170))
    return bar


cells = [
    cell("shots/set_00_now.png", BOX, "改前 · 浅色", "图标 23dp 裸放，行文字左缘差 11dp；卡里没有分隔线"),
    cell("shots/sa_02_settings_light.png", BOX, "改后 · 浅色", "统一 34dp 方片，文字与分隔线同一条左缘"),
    cell("shots/sa_05_settings_dark.png", BOX, "改后 · 深色", "同一套几何：方片 + 文字 + 发丝线"),
    cell("shots/sa_04_appearance_dark.png", BOX_DARK, "改后 · 外观页（深色）", "二级页同样对齐，行高与首页一致"),
]

cw, ch = cells[0][0].size
pad = 12
label_h = 64
W = cw * 2 + pad * 3
H = (ch + label_h) * 2 + pad * 3
canvas = Image.new("RGB", (W, H), (14, 15, 18))

for i, (im, title, sub) in enumerate(cells):
    col, row = i % 2, i // 2
    x = pad + col * (cw + pad)
    y = pad + row * (ch + label_h + pad)
    canvas.paste(label_bar(cw, title, sub), (x, y))
    canvas.paste(im, (x, y + label_h))

canvas.save(OUT)
print(OUT, canvas.size)
