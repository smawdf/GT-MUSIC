from PIL import Image, ImageDraw, ImageFont
F='C:/Windows/Fonts/msyh.ttc'
BOX=(16,1108,704,1300); S=2
def z(p):
    im=Image.open(p).convert('RGB').crop(BOX)
    return im.resize((im.width*S, im.height*S), Image.LANCZOS)
rows=[('浅色主题 · 设置页', 'shots/ab_old_set_light.png','shots/ab_new_set_light.png'),
      ('深色主题 · 设置页', 'shots/ab_old_set.png','shots/ab_new_set.png')]
tiles=[(t, z(a), z(b)) for t,a,b in rows]
w=tiles[0][1].width; h=tiles[0][1].height
gap=14; head=44; tagh=34
out=Image.new('RGB',(w*2+gap*3, (head+tagh+h+gap)*2+gap),(250,250,252))
d=ImageDraw.Draw(out); f=ImageFont.truetype(F,24); fs=ImageFont.truetype(F,20)
y=gap
for t,a,b in tiles:
    d.text((gap,y+8), t, fill=(18,18,20), font=f); y+=head
    for i,(im,cap) in enumerate([(a,'旧：只有叠色层'),(b,'新：+ 内阴影 + 底部提亮')]):
        x=gap+i*(w+gap)
        d.text((x+2,y+4), cap, fill=(90,90,96), font=fs)
        out.paste(im,(x,y+tagh))
    y+=tagh+h+gap
out.save('shots/dock_shadow_deliver.png')
print(out.size)
