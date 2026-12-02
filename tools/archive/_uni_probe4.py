from PIL import Image
from collections import Counter
def hx(p): return "#%02X%02X%02X" % p
def band(path, y0, y1, x0=40, x1=640):
    im = Image.open(path).convert("RGB")
    c = Counter()
    for y in range(y0, y1):
        for x in range(x0, x1):
            c[im.getpixel((x,y))] += 1
    print("==", path, "band", y0, y1)
    for col, n in c.most_common(5):
        print("   ", hx(col), n)
band("shots/uni_03_search.png", 690, 740)
band("shots/uni2_light_search.png", 690, 740)
band("shots/uni2_dark_search.png", 690, 740)