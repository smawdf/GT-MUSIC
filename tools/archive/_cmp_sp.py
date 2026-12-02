
import json, sys
from PIL import Image, ImageDraw, ImageFont

FONT = "C:/Windows/Fonts/msyh.ttc"

def font(sz, bold=False):
    try:
        return ImageFont.truetype(FONT, sz, index=1 if bold else 0)
    except Exception:
        return ImageFont.truetype(FONT, sz)

def fit(path, w=None, h=None):
    im = Image.open(path).convert("RGB")
    if w:
        return im.resize((w, round(im.height * w / im.width)))
    return im.resize((round(im.width * h / im.height), h))

def grid(items, out, cols, title, cell_w, pad=16, label_h=54):
    cells = []
    for label, path in items:
        im = fit(path, w=cell_w)
        cells.append((label, im))
    col_heights = [0] * cols
    for i, (_, im) in enumerate(cells):
        c = i % cols
        col_heights[c] += im.height + label_h + pad
    body_h = max(col_heights)
    W = cols * (cell_w + pad) + pad
    H = 96 + body_h + pad
    canvas = Image.new("RGB", (W, H), (18, 18, 20))
    d = ImageDraw.Draw(canvas)
    d.text((pad + 6, 26), title, font=font(30, True), fill=(240, 240, 245))
    y = [96] * cols
    for i, (label, im) in enumerate(cells):
        c = i % cols
        x = pad + c * (cell_w + pad)
        yy = y[c]
        d.text((x + 6, yy + 12), label, font=font(20), fill=(150, 200, 255))
        canvas.paste(im, (x, yy + label_h))
        y[c] = yy + label_h + im.height + pad
    canvas.save(out)
    print(out, canvas.size)

sp = [
    ("SPlayer-Next 主界面", "D:/kaifa/gt_listen/shots/sp_main.png"),
    ("音乐库（扫描本地文件夹）", "D:/kaifa/gt_listen/shots/sp_library.png"),
    ("播放页（封面取色 mesh 渐变）", "D:/kaifa/gt_listen/shots/sp_player2.png"),
    ("全屏沉浸 2560x1440", "D:/kaifa/gt_listen/shots/sp_fullscreen.png"),
]
grid(sp, "D:/kaifa/gt_listen/shots/compare_splayer.png", 2,
     "SPlayer-Next 1.2.0 · Windows 桌面端（Electron 44 / 本地+流媒体库）", 620)

three = [
    ("Mei v1.54（原版）", "D:/kaifa/gt_listen/shots/mei_player.png"),
    ("MeiloX 1.55.1（液态玻璃改造）", "D:/kaifa/gt_listen/shots/meilox_player.png"),
    ("SPlayer-Next 1.2.0（桌面）", "D:/kaifa/gt_listen/shots/sp_player2.png"),
]
grid(three, "D:/kaifa/gt_listen/shots/compare_players3.png", 3,
     "三家播放页横比：都做封面取色，方向各不同", 470)
