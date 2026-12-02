"""设置页多图对齐体检：每行图标方片 bbox / 行标题左缘 / 卡片边界 / 分隔线左端。"""
import sys
from PIL import Image

def scan(path):
    im = Image.open(path).convert("RGB")
    w, h = im.size
    print("==", path, im.size)
    # 卡片左右边界：在 y=300 一带扫白色卡片
    return im

for p in sys.argv[1:]:
    scan(p)
