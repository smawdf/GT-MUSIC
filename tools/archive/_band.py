import sys
from PIL import Image
def band(path):
    im = Image.open(path).convert('RGB')
    w,h = im.size
    # dock 胶囊横带：y 取 1180..1265 的中段 x 60..660
    px = im.crop((60,1180,660,1265))
    data = list(px.getdata())
    n = len(data)
    r = sum(p[0] for p in data)/n
    g = sum(p[1] for p in data)/n
    b = sum(p[2] for p in data)/n
    return (round(r,1), round(g,1), round(b,1))
for p in sys.argv[1:]:
    print(p, band(p))
