
from PIL import Image, ImageDraw, ImageFont

FB = "C:/Windows/Fonts/msyhbd.ttc"
FR = "C:/Windows/Fonts/msyh.ttc"
def f(sz, bold=True):
    return ImageFont.truetype(FB if bold else FR, sz)

W = 1240
PAD = 30
INNER = W - PAD*2 - 8
BG = (255,255,255)
INK = (22,22,26)
SUB = (108,108,118)
ACC = (232,64,86)

def crop(name, box, scale):
    im = Image.open("D:/kaifa/gt_listen/shots/%s.png" % name).convert("RGB")
    c = im.crop(box)
    return c.resize((int(c.width*scale), int(c.height*scale)), Image.LANCZOS)

def fit(img, maxw):
    if img.width <= maxw:
        return img
    s = maxw / img.width
    return img.resize((maxw, int(img.height*s)), Image.LANCZOS)

rows = []

# ① 运输行 old / new
cw = (INNER - 24)//2
a = fit(crop("tr_05_aftertap", (140, 990, 580, 1095), 2.0), cw)
b = fit(crop("tr_07_play2",    (140, 990, 580, 1095), 2.0), cw)
rows.append(("① 运输行（播放页中下部）",
  [("旧 · Material 图标，队列只有 1 首 → 下一首恒灰", a),
   ("新 · 自绘 44dp 字形，队列 10 首 → 下一首实心", b)]))

# ② 迷你条 old / new
a2 = fit(crop("tr_04_discover", (24, 1012, 700, 1120), 1.7), cw)
b2 = fit(crop("tr_11_mini",     (24, 1012, 700, 1120), 1.7), cw)
rows.append(("② 迷你播放条（发现页）",
  [("旧 · Icons.play_arrow_rounded / skip_next_rounded", a2),
   ("新 · 同一套字形，命中区 64dp，按下有一圈洗色", b2)]))

# ③ 播放/暂停 字形放大 old / new (zoom from tr_03 / tr_02)
a3 = fit(crop("tr_03_paused",  (280,960,440,1120), 2.4), cw)
b3 = fit(crop("tr_02_playing", (280,960,440,1120), 2.4), cw)
rows.append(("③ 播放 ↔ 暂停：300ms 变形",
  [("暂停态 · play.fill", a3),
   ("播放态 · pause.fill", b3)]))

# ④ 队列 + 下一首实证
q = fit(crop("tr_10_queue", (0,0,720,1280), 0.5), cw)
p = fit(crop("tr_08_next",  (0,0,720,1280), 0.5), cw)
rows.append(("④ 点「每日推荐」一首 = 整份列表入队",
  [("待播清单 · 10 首，当前项高亮", q),
   ("按「下一首」真的换歌：一张相片 → 宝船", p)]))

def measure(row):
    caps = row[1]
    imh = max(im.height for _, im in caps)
    return 36 + 26 + imh + 30

HEADER = 104
total_h = HEADER + sum(measure(r) for r in rows) + PAD
canvas = Image.new("RGB", (W, total_h), BG)
d = ImageDraw.Draw(canvas)

d.text((PAD, 22), "播放键重做：自绘 play.fill / pause.fill（照 MeiloX）", font=f(33), fill=INK)
d.text((PAD, 66), "旧：Material 图标；点一首歌只排一首，单集专辑的「下一首」点了没反应", font=f(17, False), fill=SUB)
d.text((PAD, 90), "新：三个键全部自绘；点歌把整份列表排进队列，下一首真的换歌", font=f(17, False), fill=SUB)
d.line((PAD, HEADER-12, W-PAD, HEADER-12), fill=(232,232,236), width=2)

y = HEADER
for title, caps in rows:
    d.text((PAD, y), title, font=f(23), fill=INK)
    y += 26 + 10
    x = PAD + 6
    for cap, img in caps:
        d.text((x, y), cap, font=f(15, False), fill=SUB)
        canvas.paste(img, (x, y+24))
        d.rectangle((x, y+24, x+img.width-1, y+23+img.height), outline=(228,228,232))
        d.rectangle((x, y+24, x+3, y+23+img.height), fill=ACC)
        x += img.width + 18
    y += max(im.height for _, im in caps) + 24 + 30

canvas.save("D:/kaifa/gt_listen/shots/tr_deliver.png")
print("saved", canvas.size)
