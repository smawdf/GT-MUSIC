from PIL import Image, ImageDraw, ImageFont

FONT = "C:/Windows/Fonts/msyh.ttc"
BAR = 46

items = [
    ("旧包 · 搜索空态（暖象牙药丸）", "shots/uni_03_search.png", "#FCFAF7"),
    ("新包 · 搜索空态（浅）", "shots/uni2_light_search.png", "#F2F2F7"),
    ("新包 · 题材色块（浅）", "shots/uni2_light_grid.png", "#F2F2F7"),
    ("新包 · 搜索结果（深）", "shots/uni2_dark_results.png", "#000000"),
    ("新包 · 搜索空态（深）", "shots/uni2_dark_search.png", "#000000"),
    ("新包 · 题材色块（深）", "shots/uni2_dark_grid.png", "#000000"),
    ("新包 · 设置（浅）", "shots/uni2_light_settings2.png", "#F2F2F7"),
    ("新包 · 设置（深）", "shots/uni2_dark_settings2.png", "#000000"),
]

ims = []
for label, path, tag in items:
    im = Image.open(path).convert("RGB")
    h = 720
    w = round(im.width * h / im.height)
    ims.append((label, im.resize((w, h), Image.LANCZOS), tag))

cols, gap, pad = 4, 16, 24
colw = max(i[1].width for i in ims)
rows = [ims[i:i+cols] for i in range(0, len(ims), cols)]

W = pad*2 + cols*colw + (cols-1)*gap
H = pad*2 + len(rows)*(720 + BAR) + (len(rows)-1)*gap
canvas = Image.new("RGB", (W, H), (24, 25, 28))
d = ImageDraw.Draw(canvas)
f = ImageFont.truetype(FONT, 21)

y = pad
for row in rows:
    for c, (label, im, tag) in enumerate(row):
        x = pad + c*(colw+gap)
        canvas.paste(im, (x, y+BAR))
        d.rectangle([x, y, x+colw, y+BAR], fill=tag)
        ink = (20,20,20) if tag.upper() in ("#FCFAF7", "#F2F2F7") else (245,245,245)
        tw = d.textlength(label, font=f)
        d.text((x + (colw-tw)/2, y+12), label, font=f, fill=ink)
    y += 720 + BAR + gap

canvas.save("shots/uni2_deliver.png")
print("shots/uni2_deliver.png", canvas.size)