from PIL import Image
import numpy as np
p = r'C:\Users\Administrator\.dsh\attachments\v1\objects\a4\a42ed8c0e2e50791924c5d72ee7dced96675fc312383f22ca98cb0fcf820bd9d'
im = Image.open(p).convert('RGB')
a = np.asarray(im).astype(float)
h, w, _ = a.shape
print('size', w, h)
lum = a.mean(axis=2)
print('mean', round(float(lum.mean()),1))
for y in range(0, h, 100):
    band = lum[y:y+100]
    print(y, round(float(band.mean()),1), round(float(band.std()),1))