import colorsys
from PIL import Image
for p in ["shots/q3_03_queue.png","shots/q3_04_cover.png","shots/q3_02_lyrics.png"]:
    im=Image.open("D:/kaifa/gt_listen/"+p).convert("RGB")
    pts=[(30,150),(360,60),(700,1200)]
    out=[]
    for (x,y) in pts:
        r,g,b=im.getpixel((x,y))
        h,s,v=colorsys.rgb_to_hsv(r/255,g/255,b/255)
        out.append(f"({x},{y})=#{r:02X}{g:02X}{b:02X} sat={s:.2f}")
    print(p, " | ".join(out))
