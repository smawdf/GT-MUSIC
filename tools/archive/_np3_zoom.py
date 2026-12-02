
from PIL import Image
pick=[17,18,19,20,21,22]
ims=[]
for n in pick:
    im=Image.open("D:/kaifa/gt_listen/shots/_np3f/%03d.png"%n).convert("RGB")
    ims.append(im.crop((0,20,360,230)).resize((720,420), Image.LANCZOS))
w,h=ims[0].size
sheet=Image.new("RGB",(w,h*len(ims)),(0,0,0))
for i,im in enumerate(ims): sheet.paste(im,(0,i*h))
sheet.save("D:/kaifa/gt_listen/shots/_np3_zoom.png")
print(sheet.size)
