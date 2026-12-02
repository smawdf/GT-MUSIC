
from PIL import Image, ImageDraw, ImageFont
F=r"C:/Windows/Fonts/msyh.ttc"
items=[("MeiloX 参照 · 浅色", r"D:/kaifa/gt_listen/shots/mx_01_launch.png"),
       ("GT Listen 新底栏 · 浅色", r"D:/kaifa/gt_listen/shots/dx_04_light2.png"),
       ("GT Listen 新底栏 · 深色", r"D:/kaifa/gt_listen/shots/dx_03_dark2.png")]
CW,CH,LAB,GAP=700,150,32,12
W=CW+2*GAP; H=len(items)*(CH+LAB+GAP)+GAP
out=Image.new("RGB",(W,H),(16,16,18)); d=ImageDraw.Draw(out)
for i,(t,p) in enumerate(items):
    im=Image.open(p).convert("RGB"); w,h=im.size
    c=im.crop((20,h-160,20+CW*1000//700,h-10)).resize((CW,CH), Image.LANCZOS)
    y=GAP+i*(CH+LAB+GAP)
    d.text((GAP,y+4), t, font=ImageFont.truetype(F,20), fill=(236,236,240))
    out.paste(c,(GAP,y+LAB))
out.save(r"D:/kaifa/gt_listen/shots/dx_deliver.png"); print(out.size)
