from PIL import Image
import numpy as np
im = Image.open(r'D:/kaifa/gt_listen/shots/_cover.jpg').convert('RGB')
print('size', im.size)
a = np.asarray(im, dtype=float)
lum = a.mean(axis=2)
print('mean luma %.1f' % lum.mean())
print('corners', a[5,5], a[5,-5], a[-5,5], a[-5,-5])
print('center', a[a.shape[0]//2, a.shape[1]//2])
print('white ratio %.3f' % (lum > 230).mean())