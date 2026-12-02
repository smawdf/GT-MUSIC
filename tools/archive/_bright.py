import sys
from PIL import Image
def bright(p):
    im = Image.open(p).convert('L').crop((0,60,720,300))
    d = list(im.getdata()); return round(sum(d)/len(d),1)
for p in sys.argv[1:]:
    print(p, bright(p))
