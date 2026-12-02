# 交付图：底栏随歌上色（浅色 · 首页两种歌），整屏 + 底栏放大
from PIL import Image, ImageDraw, ImageFont

F_BOLD = 'C:/Windows/Fonts/msyhbd.ttc'
F_REG  = 'C:/Windows/Fonts/msyh.ttc'
def f(p, s): return ImageFont.truetype(p, s)

ITEMS = [
    ('shots/dt_42_homeA.png',        'FIRESTARTER · K/DA',  '彩封偏玫红'),
    ('shots/dt_63_dark_fire.png',    '隔岸(女版) · 可楼',    '彩封偏湖蓝'),
]
DOCK = (38, 1108, 700, 1206)
BG, INK, SUB = (247, 247, 249), (28, 28, 30), (108, 110, 116)

W, pad, col_w, gap = 1900, 40, 880, 60
shot_h, zoom_h = 840, 150
H = 100 + 64 + shot_h + 34 + zoom_h + 74

canvas = Image.new('RGB', (W, H), BG)
d = ImageDraw.Draw(canvas)
d.text((pad, 24), '底栏玻璃随歌曲封面换色', font=f(F_BOLD, 44), fill=INK)
d.text((pad, 78), 'lib/core/dock_tint.dart：取封面色相 → 夹进亮度安全带 → 掺回 10% 白雾色 → 铺在玻璃上，600ms 缓动',
       font=f(F_REG, 23), fill=SUB)

def sample(im, box):
    c = im.crop(box).convert('RGB')
    px = list(c.getdata()); n = len(px)
    return tuple(round(sum(p[i] for p in px) / n) for i in range(3))

for idx, (path, song, note) in enumerate(ITEMS):
    x = pad + idx * (col_w + gap)
    im = Image.open(path).convert('RGB')
    sw = int(shot_h * im.width / im.height)
    shot = im.resize((sw, shot_h), Image.LANCZOS)
    y0 = 100 + 64
    canvas.paste(shot, (x + (col_w - sw) // 2, y0))

    d.text((x, 100 + 16), song, font=f(F_BOLD, 32), fill=INK)
    tw = d.textlength(song, font=f(F_BOLD, 32))
    d.text((x + tw + 18, 100 + 24), note, font=f(F_REG, 24), fill=SUB)

    strip = im.crop(DOCK)
    zw = col_w
    zh = int(strip.height * zw / strip.width)
    strip = strip.resize((zw, zh), Image.LANCZOS)
    ys = y0 + shot_h + 34
    canvas.paste(strip, (x, ys))
    rgb = sample(im, (62, 1128, 92, 1152))
    d.rectangle([x, ys - 10, x + zw, ys - 4], fill=rgb)
    d.text((x, ys + zh + 8), 'dock 内部采样 #%02X%02X%02X' % rgb, font=f(F_BOLD, 26), fill=rgb)

canvas.save('shots/dt_deliver.png')
print('ok', canvas.size)
