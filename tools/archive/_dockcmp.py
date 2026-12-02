from PIL import Image, ImageDraw, ImageFont

items = [
    (r"shots/ck2_10_light_normal.png", "normal"),
    (r"shots/ck2_11_light_compact.png", "compact"),
]
CROP = (0, 1080, 720, 1280)
S = 2
imgs = []
for p, name in items:
    im = Image.open(p).convert("RGB").crop(CROP)
    im = im.resize((im.width * S, im.height * S), Image.LANCZOS)
    imgs.append((im, name))

W = imgs[0][0].width
H = sum(i.height + 26 for i, _ in imgs)
out = Image.new("RGB", (W, H), (30, 30, 34))
d = ImageDraw.Draw(out)
try:
    f = ImageFont.truetype("C:/Windows/Fonts/msyh.ttc", 20)
except Exception:
    f = ImageFont.load_default()
y = 0
for im, name in imgs:
    d.text((10, y + 3), name, fill=(255, 255, 255), font=f)
    y += 26
    out.paste(im, (0, y))
    y += im.height
out.save("shots/_dockcmp.png")
print("saved", out.size)
