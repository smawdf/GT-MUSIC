# -*- coding: utf-8 -*-
"""把若干 720x1280 截图按横向拼一条，用于一次看多张。"""
import sys
from PIL import Image
out = sys.argv[1]
paths = sys.argv[2:]
ims = [Image.open(p).convert("RGB") for p in paths]
w = 360
rs = [im.resize((w, int(im.height * w / im.width)), Image.LANCZOS) for im in ims]
H = max(r.height for r in rs)
canvas = Image.new("RGB", (w * len(rs) + 8 * (len(rs) - 1), H), (12, 13, 16))
x = 0
for r in rs:
    canvas.paste(r, (x, 0)); x += w + 8
canvas.save(out)
print("saved", out, canvas.size)
