from PIL import Image, ImageDraw, ImageFont
FONT = 'C:/Windows/Fonts/msyh.ttc'
items = [
    ('shots/mode_40_home.png', '听音乐 · 首页'),
    ('shots/mode_41_discover.png', '听音乐 · 发现'),
    ('shots/mode_42_playlist.png', '听音乐 · 歌单'),
    ('shots/mode_50_book_home.png', '听书 · 首页'),
    ('shots/mode_51_book_discover.png', '听书 · 发现'),
]
W = 360
label_h = 46
scaled = []
for path, label in items:
    im = Image.open('D:/kaifa/gt_listen/' + path).convert('RGB')
    h = int(im.height * W / im.width)
    scaled.append((im.resize((W, h), Image.LANCZOS), label))
H = max(im.height for im, _ in scaled) + label_h + 64
out = Image.new('RGB', (W * len(scaled) + 16 * (len(scaled) + 1), H), (245, 245, 247))
d = ImageDraw.Draw(out)
title = ImageFont.truetype(FONT, 26)
lab = ImageFont.truetype(FONT, 20)
d.text((16, 16), 'GT Listen · 双模式（默认听音乐，可切听书）', font=title, fill=(20, 20, 20))
x = 16
for im, label in scaled:
    d.text((x, 58), label, font=lab, fill=(60, 60, 60))
    out.paste(im, (x, 58 + label_h))
    x += W + 16
out.save('D:/kaifa/gt_listen/shots/mode_deliver.png')
print(out.size)
