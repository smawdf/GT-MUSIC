from PIL import Image
import numpy as np
im = Image.open('shots/cold1.png').convert('RGB')
a = np.asarray(im).astype(int)
h, w, _ = a.shape
print('size', w, h)
# 今日主推的红色播放圆：R 高、G/B 低
r, g, b = a[:,:,0], a[:,:,1], a[:,:,2]
red = (r > 170) & (g < 110) & (b < 130)
ys, xs = np.nonzero(red)
print('red px', len(xs))
if len(xs):
    # 聚成几团：按 y 分带
    import collections
    bands = collections.Counter((ys // 100).tolist())
    for band, cnt in sorted(bands.items()):
        if cnt < 400: continue
        m = (ys // 100) == band
        print('band y', band*100, 'count', cnt, 'xrange', xs[m].min(), xs[m].max(), 'yrange', ys[m].min(), ys[m].max(), 'center', int(xs[m].mean()), int(ys[m].mean()))