
from PIL import Image, ImageStat
import colorsys
for name in ["q_05_playing","q_09_after_back","q_00_player"]:
    im = Image.open("D:/kaifa/gt_listen/shots/%s.png" % name).convert("RGB")
    pts = [(30,150),(360,60),(700,1200),(30,700),(690,700)]
    out=[]
    for p in pts:
        c = im.getpixel(p)
        h,l,s = colorsys.rgb_to_hls(*[v/255 for v in c])
        out.append("%s=%s h%.0f s%.2f l%.2f" % (p,c,h*360,s,l))
    print(name, " | ".join(out))
