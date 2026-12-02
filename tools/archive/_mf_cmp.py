from PIL import Image, ImageDraw, ImageFont
items = [("shots/mf_00_start.png","0 start"),("shots/mf_01_mid90.png","+90px"),("shots/mf_02_mid100.png","+100px more")]
CROP=(0,0,720,340); S=2
ims=[]
for p,n in items:
    im=Image.open(p).convert("RGB").crop(CROP)
    im=im.resize((im.width*S,im.height*S),Image.LANCZOS); ims.append((im,n))
W=ims[0][0].width
H=sum(i.height+26 for i,_ in ims)
out=Image.new("RGB",(W,H),(30,30,34)); d=ImageDraw.Draw(out)
f=ImageFont.truetype("C:/Windows/Fonts/msyh.ttc",20)
y=0
for im,n in ims:
    d.text((10,y+3),n,fill=(255,255,255),font=f); y+=26
    out.paste(im,(0,y)); y+=im.height
out.save("shots/_mf_top.png"); print(out.size)
# also bottom crop to see dock state
items2=[("shots/mf_00_start.png","start"),("shots/mf_01_mid90.png","+90"),("shots/mf_02_mid100.png","+100")]
ims=[]
for p,n in items2:
    im=Image.open(p).convert("RGB").crop((0,1080,720,1280))
    im=im.resize((im.width*S,im.height*S),Image.LANCZOS); ims.append((im,n))
W=ims[0][0].width; H=sum(i.height+26 for i,_ in ims)
out=Image.new("RGB",(W,H),(30,30,34)); d=ImageDraw.Draw(out)
y=0
for im,n in ims:
    d.text((10,y+3),n,fill=(255,255,255),font=f); y+=26
    out.paste(im,(0,y)); y+=im.height
out.save("shots/_mf_bottom.png"); print(out.size)
