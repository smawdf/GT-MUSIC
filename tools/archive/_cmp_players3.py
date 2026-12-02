
from PIL import Image, ImageDraw, ImageFont
FONT = "C:/Windows/Fonts/msyh.ttc"
def f(sz, b=False):
    try: return ImageFont.truetype(FONT, sz, index=1 if b else 0)
    except Exception: return ImageFont.truetype(FONT, sz)

items = [
    ("Mei v1.54（原版）", "D:/kaifa/gt_listen/shots/mei_player.png"),
    ("MeiloX 1.55.1（液态玻璃改造）", "D:/kaifa/gt_listen/shots/meilox_player.png"),
    ("SPlayer-Next 1.2.0（Windows 桌面）", "D:/kaifa/gt_listen/shots/sp_player2.png"),
]
H = 700
pad = 20
lab = 46
ims = []
for t, p in items:
    im = Image.open(p).convert("RGB")
    im = im.resize((round(im.width * H / im.height), H))
    ims.append((t, im))
W = sum(i.width for _, i in ims) + pad * (len(ims) + 1)
canvas = Image.new("RGB", (W, 96 + lab + H + pad), (18, 18, 20))
d = ImageDraw.Draw(canvas)
d.text((pad + 4, 26), "三家播放页横比：都做封面取色，方向各不同", font=f(30, True), fill=(240, 240, 245))
x = pad
for t, im in ims:
    d.text((x + 4, 96), t, font=f(20), fill=(150, 200, 255))
    canvas.paste(im, (x, 96 + lab))
    x += im.width + pad
canvas.save("D:/kaifa/gt_listen/shots/compare_players3.png")
print(canvas.size)
