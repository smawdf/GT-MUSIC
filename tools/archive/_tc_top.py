from PIL import Image, ImageDraw, ImageFont
items=[("shots/tc_10_discover0.png","d0"),("shots/tc_11_discover1.png","d1 scroll"),("shots/tc_12_discover2.png","d2 scroll")]
CROP=(0,0,720,320); S=1.9
ims=[]
for p,n in items:
    im=Image.open(p).convert("RGB").crop(CROP)
    im=im.resize((int(im.width*S),int(im.height*S)),Image.LANCZOS); ims.append((im,n))
W=sum(i.width+10 for i,_ in ims); H=max(i.height for i,_ in ims)+26
out=Image.new("RGB",(W,H),(20,20,24)); d=ImageDraw.Draw(out)
f=ImageFont.truetype("C:/Windows/Fonts/msyh.ttc",18)
x=0
for im,n in ims:
    d.text((x+4,2),n,fill=(255,255,255),font=f); out.paste(im,(x,24)); x+=im.width+10
out.save("shots/_tc_top.png"); print(out.size)
