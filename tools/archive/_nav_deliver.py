from PIL import Image, ImageDraw, ImageFont
F = ImageFont.truetype(r"C:/Windows/Fonts/msyh.ttc", 26)
FS = ImageFont.truetype(r"C:/Windows/Fonts/msyh.ttc", 20)
PW = 640          # panel width
CROPY = 230       # 从底部裁多少像素（原图 720x1280）
BG = (24, 24, 26)
FG = (245, 245, 247)
MUTED = (168, 168, 176)

def dock(path):
    im = Image.open(path).convert("RGB")
    w, h = im.size
    c = im.crop((0, h - CROPY, w, h))
    return c.resize((PW, int(c.height * PW / c.width)), Image.LANCZOS)

rows = [
    ("深色", "shots/nav_now.png", "shots/nav_new_10.png", "透镜 α0.10 平色只差 4/255；迷你条与底栏是两块不同材质；选中图标用正文色"),
    ("浅色", "shots/nav_before_light.png", "shots/nav_after_light.png", "迷你条是一块不透明的灰卡；透镜与被它盖住的玻璃几乎同色，选中全靠字重"),
]
head = 74
colh = 34
note = 34
panels = [(dock(b), dock(a)) for _, b, a, _ in rows]
ph = panels[0][0].height
W = PW * 2 + 24 * 3
H = head + len(rows) * (colh + ph + note + 26) + 20
out = Image.new("RGB", (W, H), BG)
d = ImageDraw.Draw(out)
d.text((24, 20), "底部导航栏 + 迷你播放条 · 修复前后（底栏 2x 裁切）", font=F, fill=FG)
x1, x2 = 24, 24 + PW + 24
y = head
for i, (name, _, _, why) in enumerate(rows):
    b, a = panels[i]
    d.text((x1, y + 4), f"{name} · 修复前", font=FS, fill=MUTED)
    d.text((x2, y + 4), f"{name} · 修复后", font=FS, fill=MUTED)
    y += colh
    out.paste(b, (x1, y))
    out.paste(a, (x2, y))
    y += ph
    d.text((x1, y + 8), why, font=FS, fill=MUTED)
    y += note + 26
out.save("shots/nav_fix_deliver.png")
print(out.size)
