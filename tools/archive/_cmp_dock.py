from PIL import Image, ImageDraw, ImageFont
F='/c/Windows/Fonts/msyh.ttc'.replace('/c/','C:/')
box=(0,1010,720,1280)
items=[('D:/kaifa/gt_listen/shots/meilox_01.png','MeiloX 原版'),
       ('D:/kaifa/gt_listen/shots/glass_home.png','GT Listen 浅色'),
       ('D:/kaifa/gt_listen/shots/glass_dark_home.png','GT Listen 深色')]
w=720; bar=56; gap=16
imgs=[(Image.open(p).convert('RGB').crop(box),lab) for p,lab in items]
h=imgs[0][0].height
out=Image.new('RGB',(w*3+gap*2, h+bar),(248,248,246))
d=ImageDraw.Draw(out)
f=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc',26)
for i,(im,lab) in enumerate(imgs):
    x=i*(w+gap)
    out.paste(im,(x,bar))
    d.text((x+10,12),lab,font=f,fill=(24,24,24))
out.save('D:/kaifa/gt_listen/shots/compare_dock.png')
print(out.size)
