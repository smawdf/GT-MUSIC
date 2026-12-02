from PIL import Image, ImageDraw, ImageFont
items=[("shots/mf_03_mid_up.png","mid up"),("shots/mf_04_mid_up2.png","mid up2"),("shots/mf_05_bottom.png","list bottom"),("shots/mf_06_overscroll.png","overscroll up")]
CROP=(0,1080,720,1280); S=1.6
ims=[]
for p,n in items:
    im=Image.open(p).convert("RGB").crop(CROP)
    im=im.resize((int(im.width*S),int(im.height*S)),Image.LANCZOS); ims.append((im,n))
W=ims[0][0].width; H=sum(i.height+24 for i,_ in ims)
out=Image.new("RGB",(W,H),(30,30,34)); d=ImageDraw.Draw(out)
f=ImageFont.truetype("C:/Windows/Fonts/msyh.ttc",18)
y=0
for im,n in ims:
    d.text((8,y+2),n,fill=(255,255,255),font=f); y+=24
    out.paste(im,(0,y)); y+=im.height
out.save("shots/_mf_dock4.png"); print(out.size)
