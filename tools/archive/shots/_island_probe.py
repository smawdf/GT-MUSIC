from PIL import Image
import numpy as np
p = r'C:/Users/Administrator/.dsh/attachments/v1/objects/f7/f7cdd8da73752ba7871726e32bdb8c2a871325c9d63903206f21a8b47644f26a'
im = Image.open(p).convert('RGB')
print('size', im.size)
a = np.asarray(im, dtype=float)
lum = a.mean(axis=2)
H, W = lum.shape
print('overall mean %.1f' % lum.mean())
# 顶部 0..520 行，按 40x100 网格打印平均亮度
top = lum[0:min(520, H)]
cell_h, cell_w = 40, 100
print('rows y=0..%d, cols x=0..%d' % (top.shape[0], W))
hdr = '     ' + ' '.join('%4d' % (c * cell_w // 100) for c in range(W // cell_w))
print(hdr)
for r in range(top.shape[0] // cell_h):
    y = r * cell_h
    row = top[y:y + cell_h]
    vals = [row[:, c * cell_w:(c + 1) * cell_w].mean() for c in range(W // cell_w)]
    print('%4d ' % y + ' '.join('%4d' % v for v in vals))