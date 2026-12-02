import sys
from PIL import Image

def edges(path, band, tol=6):
    im = Image.open(path).convert('RGB')
    W, H = im.size
    y0, y1 = band
    px = im.load()
    # row-wise: take column average over band
    cols = []
    for x in range(W):
        s = 0; n = 0
        for y in range(y0, y1):
            r, g, b = px[x, y]
            s += (r * 299 + g * 587 + b * 114) // 1000
            n += 1
        cols.append(s // n)
    # detect transitions vs first column
    base = cols[0]
    out = []
    prev = None
    for x in range(W):
        d = abs(cols[x] - base)
        cur = d > tol
        if prev is None or cur != prev:
            out.append((x, cols[x], cur))
            prev = cur
    return out

for p in [r"D:/kaifa/gt_listen/shots/ck2_10_light_normal.png", r"D:/kaifa/gt_listen/shots/ck2_11_light_compact.png"]:
    print(p.split('/')[-1])
    print("  normalRow band 1100-1160:", edges(p, (1100, 1160)))
    print("  dockRow  band 1180-1230:", edges(p, (1180, 1230)))
