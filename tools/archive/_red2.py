
from PIL import Image
im = Image.open(r"D:/kaifa/gt_listen/shots/nav_lib_red.png").convert("RGB")
W,H=im.size
pts=[(x,y) for y in range(1050,H) for x in range(0,W) if (lambda p: p[0]>150 and p[1]<110 and p[2]<110)(im.getpixel((x,y)))]
xs=[p[0] for p in pts]; ys=[p[1] for p in pts]
print("red bbox x", min(xs), max(xs), "y", min(ys), max(ys), "count", len(pts))

