"""把若干张同宽（或可等比缩放）的对比图纵向拼成一张总图。

为什么固定这个脚本：一轮里通常有 4 张「原版 vs 移植版」并排图，逐张发给用户
看不到全局节奏；拼一张总览图后能一眼看出标题基线、板块密度是否一致。

用法：
  python tools/_cmp_stack.py out.png A.png B.png [C.png ...] [--gap 16] [--width 928]
"""
import sys
from PIL import Image

argv = sys.argv[1:]
gap = 16
width = None
paths = []
i = 0
while i < len(argv):
    a = argv[i]
    if a == "--gap":
        gap = int(argv[i + 1])
        i += 2
        continue
    if a == "--width":
        width = int(argv[i + 1])
        i += 2
        continue
    paths.append(a)
    i += 1

if len(paths) < 2:
    raise SystemExit("用法：python tools/_cmp_stack.py out.png A.png B.png ...")

out, srcs = paths[0], paths[1:]
ims = [Image.open(p).convert("RGB") for p in srcs]
if width:
    ims = [
        im.resize((width, round(im.height * width / im.width)), Image.LANCZOS)
        for im in ims
    ]
w = max(im.width for im in ims)
h = sum(im.height for im in ims) + gap * (len(ims) - 1)
canvas = Image.new("RGB", (w, h), "#111214")
y = 0
for im in ims:
    canvas.paste(im, ((w - im.width) // 2, y))
    y += im.height + gap
canvas.save(out)
print(f"{out} {canvas.width}x{canvas.height}")
