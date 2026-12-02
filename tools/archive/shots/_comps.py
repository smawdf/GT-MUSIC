from PIL import Image
import numpy as np
from collections import deque
p = r'C:/Users/Administrator/.dsh/attachments/v1/objects/f7/f7cdd8da73752ba7871726e32bdb8c2a871325c9d63903206f21a8b47644f26a'
im = Image.open(p).convert('RGB')
a = np.asarray(im, dtype=float).mean(axis=2)
x0, x1, y0, y1 = 40, 420, 170, 310
sub = a[y0:y1, x0:x1]
mask = sub > 150
h, w = mask.shape
print('region', w, 'x', h, 'bright total', int(mask.sum()))
seen = np.zeros_like(mask, dtype=bool)
comps = []
for yy in range(h):
    for xx in range(w):
        if not mask[yy, xx] or seen[yy, xx]:
            continue
        q = deque([(yy, xx)])
        seen[yy, xx] = True
        pts = []
        while q:
            cy, cx = q.popleft()
            pts.append((cy, cx))
            for dy, dx in ((1,0),(-1,0),(0,1),(0,-1)):
                ny, nx = cy+dy, cx+dx
                if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and not seen[ny, nx]:
                    seen[ny, nx] = True
                    q.append((ny, nx))
        ys = [p[0] for p in pts]; xs = [p[1] for p in pts]
        comps.append((len(pts), x0+min(xs), x0+max(xs), y0+min(ys), y0+max(ys)))
comps.sort(reverse=True)
for c in comps[:12]:
    n, ax, bx, ay, by = c
    bw = bx-ax+1; bh = by-ay+1
    print('pix=%5d bbox x=%4d..%4d y=%4d..%4d  w=%3d h=%3d fill=%.2f' % (n, ax, bx, ay, by, bw, bh, n/(bw*bh)))