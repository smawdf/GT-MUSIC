from PIL import Image
import numpy as np
p = r'C:/Users/Administrator/.dsh/attachments/v1/objects/f7/f7cdd8da73752ba7871726e32bdb8c2a871325c9d63903206f21a8b47644f26a'
im = Image.open(p).convert('RGB')
print('size', im.size)
a = np.asarray(im, dtype=float).mean(axis=2)
# 岛区域先看清范围：找 y 170..360 内 luma>200 的连续行/列跨度
sub = a[150:380, :]
rows = (sub > 200).sum(axis=1)
for i, c in enumerate(rows):
    if c > 0:
        print('y=%d count=%d' % (150 + i, c))