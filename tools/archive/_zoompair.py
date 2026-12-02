from PIL import Image
def z(p,box,s=4):
    im=Image.open(p).convert('RGB').crop(box)
    return im.resize((im.width*s,im.height*s), Image.LANCZOS)
boxes={'left-cap':(30,1150,190,1270),'bottom-edge':(200,1230,520,1275)}
for name,box in boxes.items():
    a=z('shots/ab_old_set_light.png',box); b=z('shots/ab_new_set_light.png',box)
    out=Image.new('RGB',(a.width*2+10,a.height),(255,0,255))
    out.paste(a,(0,0)); out.paste(b,(a.width+10,0)); out.save('shots/_zoom_%s.png'%name)
    print(name, out.size)
