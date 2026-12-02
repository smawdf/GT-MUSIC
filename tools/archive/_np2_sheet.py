
import glob
from PIL import Image, ImageDraw, ImageFont
pick = [18,19,20,21,22,23,24,25,26,27,28,29,34,40]
F = ImageFont.truetype("C:/Windows/Fonts/msyh.ttc", 16)
ims=[]
for n in pick:
    p = "D:/kaifa/gt_listen/shots/_np2f/%03d.png" % n
    im = Image.open(p).convert("RGB")
    d = ImageDraw.Draw(im)
    d.rectangle([0,0,58,22], fill=(0,0,0))
    d.text((5,3), str(n), font=F, fill=(255,220,80))
    ims.append(im)
w,h = ims[0].size
cols=7; rows=2
sheet = Image.new("RGB",(w*cols, h*rows),(20,20,20))
for i,im in enumerate(ims):
    sheet.paste(im, ((i%cols)*w, (i//cols)*h))
sheet.save("D:/kaifa/gt_listen/shots/_np2_frames.png")
print(sheet.size)
