"""量设置页的横向对齐：卡片边界、图标底片、标题左缘、chevron、分割线。

用户说「设置页面也要对齐一下，不然很乱」，先量清楚再改。
"""
from PIL import Image
import sys

im = Image.open("shots/set_00_now.png").convert("RGB")
W, H = im.size
px = im.load()


def is_pink(c):
    r, g, b = c
    return r > 225 and 200 < g < 240 and 200 < b < 240 and r - b > 10


def is_gray_chevron(c):
    r, g, b = c
    return 150 < r < 205 and abs(r - g) < 8 and abs(g - b) < 8


# 每 8 行扫一次，找粉色块（图标底片）的 x 区间
print("row  y   x0..x1  w")
seen = []
for y in range(300, H - 60, 4):
    xs = [x for x in range(20, W - 20) if is_pink(px[x, y])]
    if len(xs) > 20:
        x0, x1 = xs[0], xs[-1]
        if seen and y - seen[-1][0] < 12 and abs(x0 - seen[-1][1]) < 4:
            seen[-1] = (y, x0, x1)
            continue
        seen.append((y, x0, x1))
for y, x0, x1 in seen:
    print(y, x0, x1, x1 - x0)

# 卡片左右边界：白卡压浅灰页底 #F2F2F7 上
print("\ncard edges (y=520):")
row = [px[x, 520] for x in range(W)]
xs = [x for x in range(W) if row[x] == (255, 255, 255)]
print(" white from", xs[0], "to", xs[-1])
print("card edges (y=360, 内容模式卡):")
xs = [x for x in range(W) if px[x, 360] == (255, 255, 255)]
print(" white from", xs[0], "to", xs[-1])
