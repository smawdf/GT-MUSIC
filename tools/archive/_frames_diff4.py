
import glob, os
from PIL import Image, ImageChops
files=sorted(glob.glob(r"D:/kaifa/gt_listen/shots/_np4f/*.png"))
prev=None
for f in files:
    im=Image.open(f).convert("L")
    if prev is not None:
        s=sum(ImageChops.difference(im,prev).getdata())/(im.width*im.height)
        if s>1.5: print(os.path.basename(f), round(s,2))
    prev=im
