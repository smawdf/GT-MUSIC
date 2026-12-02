
from PIL import Image, ImageDraw, ImageFont
S = "D:/kaifa/gt_listen/shots/"
FONT = "C:/Windows/Fonts/msyh.ttc"
def load(n): return Image.open(S + n).convert("RGB")
def font(sz): return ImageFont.truetype(FONT, sz)
def put(d, xy, text, sz=20, color=(60,60,66)):
    d.text(xy, text, font=font(sz), fill=color)

W, GAP, M, TOP = 360, 26, 30, 56
cells = [
    ("深色 · 主态", "am_28_main_dark.png"),
    ("深色 · 歌词（当前行 28sp）", "am_24_lyrics_dark.png"),
    ("深色 · 待播 · 329 首", "am_29_queue_dark.png"),
    ("浅色 · 主态", "am_39_main_light4.png"),
    ("浅色 · 歌词（黑字可读）", "am_37_lyrics_light3.png"),
    ("浅色 · 待播 · 329 首", "am_40_queue_light4.png"),
]
H = round(1280 * W / 720)
grid_w = M*2 + W*3 + GAP*2
CAP, grid_h = 46, TOP + (round(1280*W/720) + 46) * 2

pairs = [
    ("待播行：除当前曲全是「未知曲目」", "整张歌单先 adoptMany 入队",
     "am_10_queue_full.png", (18, 268, 702, 640), "am_29_queue_dark.png", (18, 268, 702, 640)),
    ("迷你条副标题：「张曦匀 · 第1回」", "音乐模式只写歌手",
     "am_12_discover.png", (24, 1036, 696, 1092), "am_22_mini_dark.png", (24, 1036, 696, 1092)),
    ("浅色背景：白遮罩 0.20，整片发灰", "screen 0.14 + 彩度 ×2.0",
     "am_31_main_light.png", (0, 640, 720, 1020), "am_39_main_light4.png", (0, 640, 720, 1020)),
]
def half(im, w): return im.resize((w, round(im.height * w / im.width)), Image.LANCZOS)
row3 = []
for t1, t2, fa, boxa, fb, boxb in pairs:
    ia, ib = half(load(fa).crop(boxa), W), half(load(fb).crop(boxb), W)
    c = Image.new("RGB", (W, 26 + ia.height + 32 + ib.height), (250,250,251))
    dd = ImageDraw.Draw(c)
    put(dd, (0, 0), "修复前 · " + t1, 16, (150, 60, 60))
    c.paste(ia, (0, 24)); dd.rectangle([-1, 23, W, 23+ia.height], outline=(226,226,230))
    y = 24 + ia.height + 8
    put(dd, (0, y), "修复后 · " + t2, 16, (40, 120, 70))
    c.paste(ib, (0, y + 24)); dd.rectangle([-1, y+23, W, y+23+ib.height], outline=(226,226,230))
    row3.append(c)
r3h = max(c.height for c in row3)

total_h = grid_h + 34 + 40 + r3h + 30
out = Image.new("RGB", (grid_w, total_h), (250, 250, 251))
d = ImageDraw.Draw(out)
put(d, (M, 18), "GT Listen · 音乐模式播放页 · 实机 720×1280（gt2 / Android 14）", 24, (24,24,28))
for i, (cap_t, name) in enumerate(cells):
    r, c = divmod(i, 3)
    x, y = M + c * (W + GAP), TOP + r * (H + CAP)
    out.paste(half(load(name), W), (x, y))
    d.rectangle([x-1, y-1, x+W, y+H], outline=(226,226,230))
    put(d, (x, y + H + 12), cap_t, 19, (80,80,88))
y3 = grid_h + 34
put(d, (M, y3), "三处修复（上：修复前 / 下：修复后）", 22, (24,24,28))
for i, c3 in enumerate(row3):
    out.paste(c3, (M + i * (W + GAP), y3 + 40))
out.save(S + "am_deliver.png")
print(out.size)
