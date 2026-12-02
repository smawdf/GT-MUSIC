from PIL import Image
import numpy as np
p = r'C:/Users/Administrator/.dsh/attachments/v1/objects/f7/f7cdd8da73752ba7871726e32bdb8c2a871325c9d63903206f21a8b47644f26a'
im = Image.open(p).convert('RGB')
a = np.asarray(im, dtype=float)
lum = a.mean(axis=2)
H, W = lum.shape
mask = lum > 230
sub = mask[0:420]
ys, xs = np.nonzero(sub)
print('white px in top area:', len(ys))
if len(ys):
    print('x range', xs.min(), xs.max(), 'y range', ys.min(), ys.max())
    # 按 20px 网格统计白像素数
    import collections
    cnt = collections.Counter((y // 20 * 20, x // 20 * 20) for y, x in zip(ys, xs))
    by_y = collections.Counter()
    for (yy, xx), c in cnt.items():
        by_y[yy] += c
    print('per-y white count:', sorted(by_y.items()))