"""迷你条 / 底栏「同一种玻璃」的 A/B 对比图。

同一页（浅色设置页）改前 vs 改后，再加一张深色改后：裁底部一条 2x 放大，
标签条标版本。改前 = 20261029-1607 包（迷你条容器色 α0.24 + σ12 兜底模糊、
无边缘高光），改后 = 20261029-1657 包（两条共用 navGlassShell）。
"""
from PIL import Image, ImageDraw, ImageFont

FONT = "C:/Windows/Fonts/msyh.ttc"
BOX = (30, 1030, 690, 1290)   # 迷你条 + 底栏整簇
SCALE = 2
LABEL_H = 46

ROWS = [
    ("shots/pf_06_settings.png", "改前 · 浅色（20261029-1607 包）：迷你条单独一档薄 α，无边缘高光，比底栏白一档"),
    ("shots/gs_07_light_settings.png", "改后 · 浅色（20261029-1657 包）：两条共用 navGlassShell —— 同一档容器色、同一条边缘高光、同一层 15dp 投影"),
    ("shots/gs_04_settings.png", "改后 · 深色"),
]

W = int((BOX[2] - BOX[0]) * SCALE)
imgs = []
for path, _ in ROWS:
    im = Image.open(path).convert("RGB").crop(BOX)
    imgs.append(im.resize((W, int(im.height * SCALE)), Image.LANCZOS))

H = sum(LABEL_H + im.height + 10 for im in imgs) + 10
out = Image.new("RGB", (W, H), (244, 244, 247))
d = ImageDraw.Draw(out)
font = ImageFont.truetype(FONT, 21)

y = 10
for (_, label), im in zip(ROWS, imgs):
    d.rectangle([0, y, W, y + LABEL_H], fill=(28, 28, 30))
    d.text((14, y + 12), label, font=font, fill=(245, 245, 247))
    y += LABEL_H
    out.paste(im, (0, y))
    y += im.height + 10

out.save("shots/gs_deliver.png")
print("shots/gs_deliver.png", out.size)
