from PIL import Image
im = Image.open(r"D:/kaifa/gt_listen/shots/nav_now.png").convert("RGB")
W,H = im.size
def avg(x0,y0,x1,y1):
    px = im.crop((x0,y0,x1,y1)).resize((1,1), Image.LANCZOS).getpixel((0,0))
    return px
print("size", W, H)
print("bg  page   ", avg(20, 900, 60, 940))
print("mini inside", avg(600, 1030, 700, 1050))
print("mini left  ", avg(120, 1030, 160, 1050))
print("nav inside ", avg(500, 1150, 560, 1170))
print("nav lens   ", avg(160, 1120, 220, 1140))
print("nav right  ", avg(500, 1080, 540, 1090))
print("fab inside ", avg(590, 1120, 660, 1160))
print("fab edge   ", avg(566, 1170, 572, 1180))
# 找 nav 胶囊 / mini 胶囊的垂直边界：按行平均亮度
import statistics
def rowlum(y):
    return statistics.mean(sum(im.getpixel((x,y)))/3 for x in range(60, 500, 7))
prev=None
for y in range(960, 1270, 2):
    l = rowlum(y)
    if prev is not None and abs(l-prev) > 3:
        print("edge y=%d  %.1f -> %.1f" % (y, prev, l))
    prev = l
