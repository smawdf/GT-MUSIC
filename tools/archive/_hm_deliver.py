from PIL import Image, ImageDraw, ImageFont
S='D:/kaifa/gt_listen/shots/'
FONT='C:/Windows/Fonts/msyh.ttc'
def f(sz,w=''):
    return ImageFont.truetype(FONT,sz)
BG=(238,238,240)
PAD=28
GAP=20
LABEL=46
phone_scale=0.62
pw,ph=int(720*phone_scale),int(1280*phone_scale)  # 446,793

tiles=[('meilox_01.png','MeiloX 参照·首页'),('hm_light_home.png','首页 · 听书（浅）'),
       ('hm_music_light.png','首页 · 音乐（浅）'),('hm_music_dark.png','首页 · 音乐（深）')]
# row2: dock zooms (1440x280) scaled to pw width
dw=int(pw); dh=int(280*dw/1440)
# row3: mini zoom (2160x300) scaled to pw
mw=int(pw); mh=int(300*mw/2160)

W=PAD*2+pw*4+GAP*3
H=PAD+ph+LABEL+GAP+dh+LABEL+22+mh+LABEL+80
canvas=Image.new('RGB',(W,H),BG)
d=ImageDraw.Draw(canvas)
title=f(30)
for i,(name,label) in enumerate(tiles):
    im=Image.open(S+name).convert('RGB').resize((pw,ph),Image.LANCZOS)
    x=PAD+i*(pw+GAP)
    canvas.paste(im,(x,PAD))
    d.rectangle([x-1,PAD-1,x+pw,PAD+ph],outline=(200,200,205))
    tw=d.textlength(label,font=title)
    d.text((x+(pw-tw)/2,PAD+ph+10),label,font=title,fill=(40,40,45))
y2=PAD+ph+LABEL+GAP
half=(pw*2+GAP-10)//2
for i,name in enumerate(['hm_dock_light_zoom.png','hm_dock_dark_zoom.png']):
    im=Image.open(S+name).convert('RGB').resize((half,int(280*half/1440)),Image.LANCZOS)
    x=PAD+i*(half+10)
    canvas.paste(im,(x,y2))
    lab='底栏 2x · 浅' if i==0 else '底栏 2x · 深'
    d.text((x+8,y2+im.height+8),lab,font=title,fill=(40,40,45))
y3=y2+dh+LABEL+22
im=Image.open(S+'hm_mini_zoom.png').convert('RGB')
wm=int(pw*2+GAP); hm=int(300*wm/2160)
im=im.resize((wm,hm),Image.LANCZOS)
canvas.paste(im,(PAD,y3))
d.text((PAD+8,y3+hm+8),'迷你条 3x · 不再画进度线',font=title,fill=(40,40,45))
im2=Image.open(S+'hm_mode_card2.png').convert('RGB').crop((0,840,720,1010))
wm2=int(pw); hm2=int(170*wm2/720)
im2=im2.resize((wm2,hm2),Image.LANCZOS)
x2=PAD+pw*2+GAP*2+20
canvas.paste(im2,(x2,y3+30))
d.rectangle([x2-1,y3+29,x2+wm2,y3+30+hm2],outline=(200,200,205))
d.text((x2+8,y3+30+hm2+8),'内容模式搬进设置（一行副标）',font=title,fill=(40,40,45))
canvas.save(S+'hm_deliver.png')
print('hm_deliver.png',canvas.size)
