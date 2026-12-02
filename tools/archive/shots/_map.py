from PIL import Image
import numpy as np
p = r'C:/Users/Administrator/.dsh/attachments/v1/objects/f7/f7cdd8da73752ba7871726e32bdb8c2a871325c9d63903206f21a8b47644f26a'
im = Image.open(p).convert('RGB')
a = np.asarray(im, dtype=float).mean(axis=2)
sc = 20
h, w = a.shape
small = a[:900//sc*sc, :w//sc*sc].reshape(900//sc, sc, w//sc, sc).mean(axis=(1,3))
chars = ' .:-=+*#%@'
for i, row in enumerate(small):
    line = ''.join(chars[min(len(chars)-1, int(v/256*len(chars)))] for v in row)
    print('%4d %s' % (i*sc, line))