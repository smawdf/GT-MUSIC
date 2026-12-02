from PIL import Image
im=Image.open('shots/mx_01_launch.png').convert('RGB')
c=im.crop((40,1100,700,1210))
c=c.resize((c.width*2, c.height*2), Image.LANCZOS)
c.save('shots/mx_dock_zoom.png')
print(c.size)
def avg(box):
    g=im.crop(box).convert('RGB'); px=list(g.getdata()); n=len(px)
    return '#%02X%02X%02X'%tuple(round(sum(p[i] for p in px)/n) for i in range(3))
print('selected pill area', avg((70,1120,190,1190)))
print('unselected area  ', avg((290,1120,390,1190)))
print('bar outside      ', avg((620,1120,690,1180)))
