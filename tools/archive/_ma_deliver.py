from PIL import Image, ImageDraw, ImageFont
import os
os.chdir(r"D:/kaifa/gt_listen")
items = [
    ("shots/ma_30_sheet.png",      (0, 700, 1440, 2520), "浅色 · 更多操作"),
    ("shots/ma_31_edit.png",       (0, 620, 1440, 2520), "浅色 · 调整顺序"),
    ("shots/ma_21_info.png",       (0, 900, 1440, 2520), "浅色 · 歌曲信息"),
    ("shots/ma_40_sheet_dark.png", (0, 700, 1440, 2520), "深色 · 更多操作"),
]
font_path = "C:/Windows/Fonts/msyh.ttc"
f  = ImageFont.truetype(font_path, 26)
fs = ImageFont.truetype(font_path, 20)
W = 490
panels = []
for path, box, label in items:
    im = Image.open(path).convert("RGB").crop(box)
    h = int(im.height * W / im.width)
    panels.append((im.resize((W, h), Image.LANCZOS), label))
H = max(p[0].height for p in panels)
PAD, GAP, LAB = 16, 18, 58
out = Image.new("RGB", (PAD*2 + W*4 + GAP*3, PAD*2 + H + LAB), (245, 245, 247))
d = ImageDraw.Draw(out)
for i, (im, label) in enumerate(panels):
    x = PAD + i * (W + GAP)
    d.text((x + W/2, PAD + 24), label, font=f, fill=(28, 28, 30), anchor="mm")
    out.paste(im, (x, PAD + LAB))
out.save("shots/ma_deliver.png")
print(out.size)
