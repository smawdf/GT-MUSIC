# -*- coding: utf-8 -*-
"""把一组 720x1280 截图拼成带标题的网格图。"""
import sys
from PIL import Image, ImageDraw, ImageFont

def grid(items, out, cols=4, cell_w=300, title="", bg=(16, 17, 21)):
    font = ImageFont.truetype("C:/Windows/Fonts/msyh.ttc", 15)
    tfont = ImageFont.truetype("C:/Windows/Fonts/msyh.ttc", 20)
    thumbs = []
    for label, path in items:
        im = Image.open(path).convert("RGB")
        h = int(im.height * cell_w / im.width)
        thumbs.append((label, im.resize((cell_w, h), Image.LANCZOS)))
    cell_h = max(t[1].height for t in thumbs) + 34
    rows = (len(thumbs) + cols - 1) // cols
    pad = 12
    head = 34 if title else 0
    W = pad + (cell_w + pad) * min(cols, len(thumbs))
    H = head + pad + (cell_h + pad) * rows
    canvas = Image.new("RGB", (W, H), bg)
    draw = ImageDraw.Draw(canvas)
    if title:
        draw.text((pad, 6), title, font=tfont, fill=(235, 235, 240))
    for i, (label, th) in enumerate(thumbs):
        cx = pad + (i % cols) * (cell_w + pad)
        cy = head + pad + (i // cols) * (cell_h + pad)
        canvas.paste(th, (cx, cy))
        draw.text((cx + 4, cy + th.height + 8), label, font=font, fill=(210, 210, 220))
        draw.rectangle([cx, cy, cx + cell_w - 1, cy + th.height - 1], outline=(60, 62, 70))
    canvas.save(out)
    print("saved", out, canvas.size)

if __name__ == "__main__":
    import json
    cfg = json.load(open(sys.argv[1], encoding="utf-8"))
    grid([(d["label"], d["path"]) for d in cfg["items"]], cfg["out"],
         cols=cfg.get("cols", 4), cell_w=cfg.get("cell_w", 300), title=cfg.get("title", ""))
