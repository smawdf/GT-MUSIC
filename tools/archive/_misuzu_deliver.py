from PIL import Image, ImageDraw, ImageFont
S = "D:/kaifa/gt_listen/shots/"
FONT = "C:/Windows/Fonts/msyh.ttc"
f = ImageFont.truetype(FONT, 26)
fs = ImageFont.truetype(FONT, 20)

panels = [
    ("misuzu_emu_02.png", "① 挂载：本地 / WebDAV / Jellyfin"),
    ("misuzu_emu_08.png", "② 扫库：3 首 · 3 分钟"),
    ("misuzu_emu_09.png", "③ 歌曲列表：内嵌封面自动出图"),
    ("misuzu_emu_15.png", "④ 播放页：封面高斯模糊作背景"),
    ("misuzu_emu_16.png", "⑤ 歌词页：汉字自动振假名"),
    ("misuzu_emu_17.png", "⑥ 译文：原文+假名+中文"),
]
W, H = 720, 1280
scale = 0.5
pw, ph = int(W*scale), int(H*scale)
cols, rows = 3, 2
gap, pad, cap = 14, 26, 46
cw = cols*pw + (cols-1)*gap + pad*2
chh = rows*(ph+cap) + (rows-1)*gap + pad*2 + 66
canvas = Image.new("RGB", (cw, chh), (14, 15, 18))
d = ImageDraw.Draw(canvas)
d.text((pad, 18), "Misuzu Music v1.0.21 · 雷电 gt2 实机（720x1280）", font=f, fill=(240,240,245))
for i,(fn,label) in enumerate(panels):
    r, c = divmod(i, cols)
    x = pad + c*(pw+gap); y = 66 + pad + r*(ph+cap+gap)
    im = Image.open(S+fn).convert("RGB").resize((pw, ph), Image.LANCZOS)
    canvas.paste(im, (x, y))
    d.text((x, y+ph+8), label, font=fs, fill=(170,175,185))
canvas.save(S+"misuzu_deliver.png")
print("deliver", canvas.size)

# ruby zoom: current line of 17 around y 520..700
im = Image.open(S+"misuzu_emu_17.png").convert("RGB")
crop = im.crop((80, 500, 660, 730)).resize((580*2, 230*2), Image.LANCZOS)
z = Image.new("RGB", (crop.width, crop.height+52), (14,15,18))
z.paste(crop, (0, 44))
dz = ImageDraw.Draw(z)
dz.text((12, 10), "注音（ruby）放大 2x：ふたり / かげ / かさ，注音字号 = 正文 x 0.35", font=fs, fill=(235,235,240))
z.save(S+"misuzu_ruby_zoom.png")
print("zoom", z.size)