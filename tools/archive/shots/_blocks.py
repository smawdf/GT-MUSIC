from PIL import Image
import numpy as np
from collections import deque
p = r'C:/Users/Administrator/.dsh/attachments/v1/objects/f7/f7cdd8da73752ba7871726e32bdb8c2a871325c9d63903206f21a8b47644f26a'
im = Image.open(p).convert('RGB')
a = np.asarray(im, dtype=float).mean(axis=2)
sc = 4
h, w = a.shape
small = a[:h//sc*sc, :w//sc*sc].reshape(h//sc, sc, w//sc, sc).mean(axis=(1,3))
mask = small > 200
hh, ww = mask.shape
seen = np.zeros_like(mask, dtype=bool)
out = []
for yy in range(hh):
    for xx in range(ww):
        if not mask[yy, xx] or seen[yy, xx]:
            continue
        q = deque([(yy, xx)]); seen[yy, xx] = True; pts = 0
        ax=bx=xx; ay=by=yy
        while q:
            cy, cx = q.popleft(); pts += 1
            if cx<ax: ax=cx
            if cx>bx: bx=cx
            if cy<ay: ay=cy
            if cy>by: by=cy
            for dy, dx in ((1,0),(-1,0),(0,1),(0,-1)):
                ny, nx = cy+dy, cx+dx
                if 0 <= ny < hh and 0 <= nx < ww and mask[ny, nx] and not seen[ny, nx]:
                    seen[ny, nx] = True; q.append((ny, nx))
        bw = bx-ax+1; bh = by-ay+1
        fill = pts/(bw*bh)
        out.append((pts, ax*sc, bx*sc, ay*sc, by*sc, bw*sc, bh*sc, fill))
out.sort(reverse=True)
print('components (>=600px area, fill>0.55, square-ish):')
for o in out:
    pts, ax, bx, ay, by, bw, bh, fill = o
    if bw*bh < 600: continue
    tag = 'BLOCK' if fill > 0.72 and 0.6 < bw/bh < 1.7 else ''
    print('area=%6d x=%4d..%4d y=%4d..%4d w=%4d h=%4d fill=%.2f %s' % (bw*bh, ax, bx, ay, by, bw, bh, fill, tag))