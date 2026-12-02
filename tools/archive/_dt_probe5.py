
from PIL import Image, ImageChops
a=Image.open('shots/dt_40_fire.png').convert('RGB')
b=Image.open('shots/dt_41_lan.png').convert('RGB')
print('size',a.size)
d=ImageChops.difference(a,b)
print('mean diff whole', sum(d.convert('L').getdata())/ (a.size[0]*a.size[1]))
box=(38,1140,540,1240)
for n,im in (('fire',a),('lan',b)):
    c=im.crop(box)
    px=list(c.getdata())
    r=sum(p[0] for p in px)/len(px); g=sum(p[1] for p in px)/len(px); bl=sum(p[2] for p in px)/len(px)
    print(n,'dock avg #%02X%02X%02X'%(round(r),round(g),round(bl)))
