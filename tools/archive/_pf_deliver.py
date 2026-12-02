"""把「迷你条玻璃 + 下一首」三项修正拼成一张交付图。

每行 = 一条 44px 标签条 + 一张 2x 放大的底部裁剪（同色系换行时视觉可比）。
左：改前（1516 包），右列没有 —— 用逐行竖排，宽度统一 1440。
"""
from PIL import Image, ImageDraw, ImageFont

FONT = "C:/Windows/Fonts/msyh.ttc"
W = 1440          # 720 * 2
LABEL_H = 44
GAP = 10

ROWS = [
    ("shots/n1_state.png", (0, 1010, 720, 1160), "改前 · 普通态：下一首是灰的（20261029-1516 包）"),
    ("shots/pf_01_before.png", (0, 1010, 720, 1160), "改后 · 普通态：可按，玻璃透到能看见背后卡片（20261029-1607 包）"),
    ("shots/pf_05_compact.png", (0, 1150, 720, 1280), "改后 · 紧凑态：收成一行后这颗键还在"),
    ("shots/pf_09_dark_compact.png", (0, 1150, 720, 1280), "改后 · 深色紧凑态"),
]


def load(path, box):
    im = Image.open(path).convert("RGB").crop(box)
    return im.resize((W, im.height * 2), Image.LANCZOS)


imgs = [load(p, b) for p, b, _ in ROWS]
H = sum(LABEL_H + im.height + GAP for im in imgs) + GAP
out = Image.new("RGB", (W, H), (244, 244, 247))
d = ImageDraw.Draw(out)
f = ImageFont.truetype(FONT, 24)

y = GAP
for (_, _, label), im in zip(ROWS, imgs):
    d.rectangle([0, y, W, y + LABEL_H], fill=(28, 28, 30))
    d.text((16, y + 10), label, font=f, fill=(245, 245, 247))
    y += LABEL_H
    out.paste(im, (0, y))
    y += im.height + GAP

out.save("shots/pf_deliver.png")
print("shots/pf_deliver.png", out.size)
