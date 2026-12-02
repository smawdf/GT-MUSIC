from PIL import Image, ImageDraw, ImageFont
F='C:/Windows/Fonts/msyh.ttc'
def crop(p,box,s):
    im=Image.open(p).convert('RGB').crop(box)
    return im.resize((im.width*s,im.height*s), Image.LANCZOS)
BOX=(16,1108,704,1300)
rows=[('浅色主题 · 设置页（底栏压在纸面上，最容易看出边缘）',
       crop('shots/ab_old_set_light.png',BOX,2), crop('shots/ab_new_set_light.png',BOX,2)),
      ('深色主题 · 设置页',
       crop('shots/ab_old_set.png',BOX,2), crop('shots/ab_new_set.png',BOX,2))]
ZB=(34,1150,214,1275)
zooms=[('4× 放大：胶囊左端（上旧 / 下新）',
        crop('shots/ab_old_set_light.png',ZB,4), crop('shots/ab_new_set_light.png',ZB,4))]
f=ImageFont.truetype(F,26); fs=ImageFont.truetype(F,20)
gap=16; head=46; tagh=32
W = max(rows[0][1].width*2+gap*3, zooms[0][1].width*2+gap*3)
H = gap + (head+tagh+rows[0][1].height+gap)*2 + (head+tagh+zooms[0][1].height+gap)
out=Image.new('RGB',(W,H),(250,250,252)); d=ImageDraw.Draw(out); y=gap
for title,a,b in rows:
    d.text((gap,y+6), title, fill=(18,18,20), font=f); y+=head
    for i,(im,cap) in enumerate([(a,'旧：只有叠色层'),(b,'新：+ 内阴影 + 提亮')]):
        x=gap+i*(a.width+gap)
        d.text((x+2,y+2), cap, fill=(96,96,102), font=fs)
        out.paste(im,(x,y+tagh))
    y+=tagh+a.height+gap
for title,a,b in zooms:
    d.text((gap,y+6), title, fill=(18,18,20), font=f); y+=head
    for i,(im,cap) in enumerate([(a,'旧'),(b,'新')]):
        x=gap+i*(a.width+gap)
        d.text((x+2,y+2), cap, fill=(96,96,102), font=fs)
        out.paste(im,(x,y+tagh))
    y+=tagh+a.height+gap
out.save('shots/dock_shadow_deliver.png'); print(out.size)
