from PIL import Image
import numpy as np
p = r'C:/Users/Administrator/.dsh/attachments/v1/objects/f7/f7cdd8da73752ba7871726e32bdb8c2a871325c9d63903206f21a8b47644f26a'
im = Image.open(p).convert('RGB')
a = np.asarray(im, dtype=float)
lum = a.mean(axis=2)
x0, x1, y0, y1, step = 60, 340, 170, 350, 4
print('x %d..%d  y %d..%d  step %d' % (x0, x1, y0, y1, step))
for y in range(y0, y1, step):
    row = ''
    for x in range(x0, x1, step):
        v = lum[y:y + step, x:x + step].mean()
        row += '#' if v > 230 else ('*' if v > 180 else ('+' if v > 120 else ('.' if v > 60 else ' ')))
    print('%4d %s' % (y, row))