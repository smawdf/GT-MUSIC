
from PIL import Image, ImageDraw, ImageFont

ITEMS = [
    ("shots/np_22_dark_main.png",   "封面态 · 深色"),
    ("shots/np_23_dark_lyrics.png", "歌词态 · 深色（译文/远景虚焦）"),
    ("shots/np_20_light_main.png",  "封面态 · 浅色"),
    ("shots/np_21_light_lyrics.png","歌词态 · 浅色"),
]
W = 380
PAD = 16
LABEL_H = 34
COLS, ROWS = 2, 2

tiles = []
for path, label in ITEMS:
    im = Image.open(path).convert("RGB")
    h = round(im.height * W / im.width)
    tiles.append((im.resize((W, h), Image.LANCZOS), label))

th = max(t[0].height for t in tiles)
out_w = PAD + COLS * (W + PAD)
out_h = PAD + ROWS * (th + LABEL_H + PAD)
canvas = Image.new("RGB", (out_w, out_h), (24, 24, 26))
d = ImageDraw.Draw(canvas)
font = ImageFont.truetype("C:/Windows/Fonts/msyh.ttc", 19)

for i, (im, label) in enumerate(tiles):
    c, r = i % COLS, i // COLS
    x = PAD + c * (W + PAD)
    y = PAD + r * (th + LABEL_H + PAD)
    canvas.paste(im, (x, y))
    d.text((x + 2, y + th + 8), label, font=font, fill=(226, 226, 230))

canvas.save("shots/np_deliver.png")
print("saved", canvas.size)
