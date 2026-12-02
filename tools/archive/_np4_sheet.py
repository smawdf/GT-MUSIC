
from PIL import Image, ImageDraw, ImageFont
F=ImageFont.truetype("C:/Windows/Fonts/msyh.ttc",22)
def sheet(picks, box, scale, out, cols):
    ims=[]
    for n in picks:
        im=Image.open("D:/kaifa/gt_listen/shots/_np4f/%03d.png"%n).convert("RGB")
        if box: im=im.crop(box)
        im=im.resize((int(im.width*scale),int(im.height*scale)), Image.LANCZOS)
        d=ImageDraw.Draw(im); d.rectangle([0,0,60,28],fill=(0,0,0)); d.text((6,2),str(n),font=F,fill=(255,220,80))
        ims.append(im)
    w,h=ims[0].size; rows=(len(ims)+cols-1)//cols
    s=Image.new("RGB",(w*cols,h*rows),(15,15,15))
    for i,im in enumerate(ims): s.paste(im,((i%cols)*w,(i//cols)*h))
    s.save(out); print(out, s.size)
sheet([23,24,25,26,27,28,29,30,31,32,34,40], None, 0.5, "D:/kaifa/gt_listen/shots/_np4_row.png", 12)
sheet([23,24,25,26,27,28,29,30,31,32,34,40], (0,40,720,460), 0.55, "D:/kaifa/gt_listen/shots/_np4_top.png", 6)
