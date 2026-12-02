from PIL import Image, ImageDraw, ImageFont
FONT = "C:/Windows/Fonts/msyh.ttc"
def f(sz, bold=False):
    try:
        return ImageFont.truetype(FONT, sz)
    except Exception:
        return ImageFont.load_default()

OLD = "D:/kaifa/gt_listen/shots/mq_00_launch.png"
NEW = "D:/kaifa/gt_listen/shots/perf_00_home.png"

# (label, box)
ROWS = [
    ("迷你播放条", (30, 1030, 690, 1120)),
    ("底部导航栏", (30, 1130, 690, 1250)),
]
S = 1.7
PAD = 16
LAB = 34
HEAD = 74

old = Image.open(OLD).convert("RGB")
new = Image.open(NEW).convert("RGB")

crops = []
for label, box in ROWS:
    a = old.crop(box)
    b = new.crop(box)
    w = int(a.width * S)
    h = int(a.height * S)
    crops.append((label, a.resize((w, h), Image.LANCZOS), b.resize((w, h), Image.LANCZOS)))

cell_w = crops[0][1].width
cell_h = crops[0][1].height
W = PAD * 3 + cell_w * 2
H = HEAD + PAD + sum(c[1].height + LAB + PAD for c in crops) + 26

canvas = Image.new("RGB", (W, H), (18, 18, 20))
d = ImageDraw.Draw(canvas)
d.text((PAD, 18), "迷你条 / 底栏 玻璃透明度：容器 α 0.40 → 0.25", font=f(26), fill=(255, 255, 255))
d.text((PAD, 46), "同一页、同一首歌，深色主题；玻璃参数只改了容器色的 α", font=f(17), fill=(150, 150, 158))

y = HEAD + PAD
for label, a, b in crops:
    d.text((PAD + 4, y), label, font=f(20), fill=(210, 210, 216))
    y += LAB
    canvas.paste(a, (PAD, y))
    canvas.paste(b, (PAD * 2 + cell_w, y))
    d.text((PAD + 8, y + 8), "之前", font=f(16), fill=(255, 235, 120))
    d.text((PAD * 2 + cell_w + 8, y + 8), "现在", font=f(16), fill=(140, 235, 160))
    y += cell_h + PAD

out = "D:/kaifa/gt_listen/shots/gx_deliver.png"
canvas.save(out)
print(out, canvas.size)
