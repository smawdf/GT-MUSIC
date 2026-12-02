
from PIL import Image
for name in ["nav_lib_01.png","nav_lib_02_dark.png"]:
    im = Image.open(r"D:/kaifa/gt_listen/shots/"+name).convert("RGB")
    W,H = im.size
    print("==",name)
    # vertical scan at x=300 (in the tab pill, away from icons)
    x=300
    prev=None
    for y in range(1050,H):
        p=im.getpixel((x,y))
        if prev is None or max(abs(p[i]-prev[i]) for i in range(3))>6:
            print("  y=%d %s"%(y,p))
        prev=p

