
import glob, os
from PIL import Image, ImageChops
files = sorted(glob.glob(r"D:/kaifa/gt_listen/shots/_np3f/*.png"))
prev=None
for f in files:
    im = Image.open(f).convert("L")
    if prev is not None:
        d = ImageChops.difference(im, prev)
        s = sum(d.getdata())/(im.width*im.height)
        if s>1.5: print(os.path.basename(f), round(s,2))
    prev=im
