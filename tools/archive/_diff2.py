from PIL import Image
import numpy as np
a = np.asarray(Image.open('shots/z0.png').convert('RGB')).astype(int)
b = np.asarray(Image.open('shots/z1.png').convert('RGB')).astype(int)
d = (np.abs(a-b).sum(axis=2) > 24)
print('changed px', int(d.sum()))