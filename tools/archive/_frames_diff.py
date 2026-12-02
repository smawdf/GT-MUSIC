
import glob, os
from PIL import Image, ImageChops
files = sorted(glob.glob(r"D:/kaifa/gt_listen/shots/_np2f/*.png"))
prev=None
for f in files:
    im = Image.open(f).convert("L")
    if prev is not None:
        d = ImageChops.difference(im, prev)
        s = sum(d.getdata())/ (im.width*im.height)
        print(os.path.basename(f), round(s,2))
    prev=im
