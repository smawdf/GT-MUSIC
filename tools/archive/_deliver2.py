from PIL import Image, ImageDraw, ImageFont
F = 'C:/Windows/Fonts/msyh.ttc'
def z(p, box=(30,1115,250,1290), s=3):
    im = Image.open(p).convert('RGB').crop(box)
    return im.resize((im.width*s, im.height*s), Image.LANCZOS)
def lbl(w, text, color=(24,24,26)):
    h=40
    im=Image.new('RGB',(w,h),(255,255,255))
    d=ImageDraw.Draw(im); f=ImageFont.truetype(F,22)
    d.text((10,8), text, fill=color, font=f)
    return im
rows=[[('shots/ab_old_light.png','旧：无内阴影'),('shots/ab_new_light.png','新：内阴影 + 提亮')],
      [('shots/ab_old_dark.png','旧：无内阴影'),('shots/ab_new_dark.png','新：内阴影 + 提亮')]]
tiles=[[ (z(p),t) for p,t in r] for r in rows]
w = tiles[0][0][0].width
gap=10
out_w = w*2+gap*3
out_h = 0
blocks=[]
for r in tiles:
    hh = r[0][0].height + 40
    blocks.append(hh); out_h += hh+gap
out_h += 40*2 + gap   # 两行小标题
out = Image.new('RGB',(out_w, 40*2+out_h), (250,250,252))
y=0
d=ImageDraw.Draw(out); fh=ImageFont.truetype(F,26)
for i,(tag,r) in enumerate(zip(['浅色（跟随系统）','深色'],tiles)):
    d.text((gap, y+6), tag, fill=(20,20,22), font=fh)
    y+=40
    for j,(im,t) in enumerate(r):
        x = gap + j*(w+gap)
        out.paste(lbl(im.width,t),(x,y)); out.paste(im,(x,y+40))
    y += blocks[i]+gap
out.save('shots/dock_shadow_deliver.png')
print(out.size)
