
from PIL import Image
pick=[19,22,26]
ims=[]
for n in pick:
    im=Image.open("D:/kaifa/gt_listen/shots/_np2f/%03d.png"%n).convert("RGB")
    ims.append(im.resize((im.width*2, im.height*2), Image.LANCZOS))
w,h=ims[0].size
sheet=Image.new("RGB",(w*len(ims),h),(0,0,0))
for i,im in enumerate(ims): sheet.paste(im,(i*w,0))
sheet.crop((0,0,sheet.width,int(h*0.45))).save("D:/kaifa/gt_listen/shots/_np2_zoom.png")
print(sheet.size)
