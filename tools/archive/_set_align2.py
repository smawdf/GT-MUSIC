"""设置页对齐实测：卡片纵向范围、行内文字左缘、右侧控件右缘、行间是否有分隔线。"""
from PIL import Image

im = Image.open("shots/set_00_now.png").convert("RGB")
W, H = im.size
px = im.load()
WHITE = (255, 255, 255)


def card_spans(x=360):
    spans, start = [], None
    for y in range(120, H):
        white = px[x, y] == WHITE
        if white and start is None:
            start = y
        elif not white and start is not None:
            if y - start > 30:
                spans.append((start, y - 1))
            start = None
    if start is not None:
        spans.append((start, H - 1))
    return spans


print("白卡纵向范围（x=360）:")
for a, b in card_spans():
    print(f"  y {a}..{b}  h={b-a+1}")

# 文字左缘：在给定 y 行上找第一个非白、非粉的暗像素
def text_left(y, x0=130, x1=400):
    for x in range(x0, x1):
        r, g, b = px[x, y]
        if (r + g + b) / 3 < 120:
            return x
    return None


print("\n各行标题左缘（x）:")
for y in (365, 537, 675, 813, 950, 1025):
    print(f"  y={y} -> {text_left(y)}")

# 右侧控件右缘：找该行最右的非白像素
def right_edge(y, x0=400, x1=690):
    for x in range(x1, x0, -1):
        r, g, b = px[x, y]
        if abs(r - 255) + abs(g - 255) + abs(b - 255) > 24:
            return x
    return None


print("\n各行右侧控件右缘（x）:")
for y in (365, 537, 675, 813, 950):
    print(f"  y={y} -> {right_edge(y)}")

# 行间分隔线：在卡内某列上找 #E6E6E6 附近的横线
print("\n行间分隔线（x=300 扫 y，找 200..235 的灰）:")
hits = []
for y in range(430, H):
    r, g, b = px[300, y]
    if 200 < r < 240 and abs(r - g) < 4 and abs(g - b) < 4:
        hits.append(y)
print(" ", hits[:40])
