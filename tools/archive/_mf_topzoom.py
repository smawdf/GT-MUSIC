from PIL import Image, ImageDraw, ImageFont
pairs=[("shots/mf_00_start.png","start"),("shots/mf_02_mid100.png","+100")]
CROP=(0,0,420,220); S=3
ims=[]
for p,n in pairs:
    im=Image.open(p).convert("RGB").crop(CROP)
    im=im.resize((im.width*S,im.height*S),Image.LANCZOS); ims.append((im,n))
W=sum(i.width+12 for i,_ in ims); H=max(i.height for i,_ in ims)+28
out=Image.new("RGB",(W,H),(20,20,24)); d=ImageDraw.Draw(out)
f=ImageFont.truetype("C:/Windows/Fonts/msyh.ttc",20)
x=0
for im,n in ims:
    d.text((x+6,2),n,fill=(255,255,255),font=f)
    out.paste(im,(x,26)); x+=im.width+12
out.save("shots/_mf_topzoom.png"); print(out.size)
