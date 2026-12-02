import sys
from collections import Counter
from PIL import Image
import glob, os

def top(im, n=8):
    px = im.convert("RGB").resize((im.width//2, im.height//2)).getdata()
    c = Counter(px)
    return c, len(px)

def hx(t): return "#%02X%02X%02X" % t

for p in sorted(glob.glob("shots/uni2_*.png")):
    im = Image.open(p).convert("RGB")
    c, total = top(im)
    print("==", os.path.basename(p), im.size)
    for col, cnt in c.most_common(6):
        print("   ", hx(col), "%.1f%%" % (100*cnt/total))
    cheap = sum(cnt for col, cnt in c.items() if col == (252,250,247))
    page  = sum(cnt for col, cnt in c.items() if col == (242,242,247))
    print("    warm #FCFAF7: %.3f%%   page #F2F2F7: %.1f%%" % (100*cheap/total, 100*page/total))