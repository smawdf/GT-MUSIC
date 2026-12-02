# 拼一张「MeiloX 原版 vs GT Listen 新皮肤」对照图。
# 用法：python tools/_cmp_skin.py
from PIL import Image, ImageDraw, ImageFont

FONT = "C:/Windows/Fonts/msyh.ttc"
W = 360  # 每格宽度（原图 720 的一半）

ROWS = [
    ("首页", "shots/meilox_01.png", "shots/skin_home_light.png"),
    ("发现", "shots/meilox_discover.png", "shots/skin_discover_light.png"),
    ("播放页", "shots/meilox_player.png", "shots/skin_play_dark.png"),
]
HEAD = ("MeiloX 1.55.1（参照）", "GT Listen 1.0.1（新皮肤）")


def load(path):
    im = Image.open(path).convert("RGB")
    h = round(im.height * W / im.width)
    return im.resize((W, h), Image.LANCZOS)


def main():
    title_h, head_h, label_h = 74, 40, 30
    cells = [(load(a), load(b)) for _, a, b in ROWS]
    row_h = max(max(x.height, y.height) for x, y in cells) + label_h
    total_w = W * 2 + 24 * 3
    total_h = title_h + head_h + row_h * len(ROWS) + 24
    canvas = Image.new("RGB", (total_w, total_h), (18, 18, 20))
    d = ImageDraw.Draw(canvas)
    f_title = ImageFont.truetype(FONT, 30)
    f_head = ImageFont.truetype(FONT, 20)
    f_label = ImageFont.truetype(FONT, 18)
    d.text((24, 20), "同一套观感：MeiloX 原版 vs GT Listen 新皮肤（等宽缩放，逐屏对照）",
           font=f_title, fill=(245, 245, 248))
    for i, (name, _a, _b) in enumerate(ROWS):
        y = title_h + i * row_h
        d.text((24, y + 8), name, font=f_head, fill=(255, 92, 122))
    for i, text in enumerate(HEAD):
        x = 24 + i * (W + 24)
        d.text((x, title_h + label_h + 4), text, font=f_head, fill=(200, 200, 208))
    base = title_h + head_h
    for i, (left, right) in enumerate(cells):
        y = base + i * row_h + label_h
        canvas.paste(left, (24, y))
        canvas.paste(right, (24 + W + 24, y))
    canvas.save("shots/compare_meilox_skin.png")
    print("shots/compare_meilox_skin.png", canvas.size)


main()
