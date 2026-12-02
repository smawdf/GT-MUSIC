import sys
from PIL import Image, ImageDraw, ImageFont

FONT = "C:/Windows/Fonts/msyh.ttc"
def label(img, text, sub=""):
    w, h = img.size
    bar = 92
    out = Image.new("RGB", (w, h + bar), (250, 250, 250))
    out.paste(img, (0, bar))
    d = ImageDraw.Draw(out)
    f1 = ImageFont.truetype(FONT, 30)
    f2 = ImageFont.truetype(FONT, 22)
    d.text((18, 14), text, font=f1, fill=(20, 20, 24))
    if sub:
        d.text((18, 52), sub, font=f2, fill=(110, 110, 118))
    return out

items = [
    ("shots/mei_01.png", "Mei v1.54", "首页 · 网易云个性化推荐"),
    ("shots/mei_player.png", "Mei · 播放页", "封面取色渐变 + 圆角封面"),
    ("shots/meilox_01.png", "MeiloX 1.55.1", "首页 · 大标题 + 液态玻璃 tab bar"),
    ("shots/meilox_player.png", "MeiloX · 播放页", "液态玻璃按钮 + 动态取色背景"),
]
tiles = [label(Image.open(p).convert("RGB"), t, s) for p, t, s in items]
w, h = tiles[0].size
cols, rows = 2, 2
pad, title = 20, 96
canvas = Image.new("RGB", (cols*w + pad*(cols+1), title + rows*h + pad*(rows+1)), (255, 255, 255))
d = ImageDraw.Draw(canvas)
d.text((pad+4, 26), "同一套代码的两个分支：Mei（原版） vs MeiloX（Apple Music 液态玻璃改造）", font=ImageFont.truetype(FONT, 34), fill=(15, 15, 18))
for i, t in enumerate(tiles):
    r, c = divmod(i, cols)
    canvas.paste(t, (pad + c*(w+pad), title + pad + r*(h+pad)))
canvas.save("shots/compare_mei_meilox.png")
print("saved", canvas.size)
