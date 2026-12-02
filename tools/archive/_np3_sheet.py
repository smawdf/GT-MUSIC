
from PIL import Image, ImageDraw, ImageFont
pick=[16,17,18,19,20,21,22,23,24,25,26,28,30,33]
F=ImageFont.truetype("C:/Windows/Fonts/msyh.ttc",16)
ims=[]
for n in pick:
    im=Image.open("D:/kaifa/gt_listen/shots/_np3f/%03d.png"%n).convert("RGB")
    d=ImageDraw.Draw(im); d.rectangle([0,0,58,22],fill=(0,0,0)); d.text((5,3),str(n),font=F,fill=(255,220,80))
    ims.append(im)
w,h=ims[0].size; cols=7; rows=2
sheet=Image.new("RGB",(w*cols,h*rows),(20,20,20))
for i,im in enumerate(ims): sheet.paste(im,((i%cols)*w,(i//cols)*h))
sheet.save("D:/kaifa/gt_listen/shots/_np3_frames.png")
print("ok")
