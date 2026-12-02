from PIL import Image, ImageDraw, ImageFont
F="C:/Windows/Fonts/msyh.ttc"
f_row=ImageFont.truetype(F,24); f_tag=ImageFont.truetype(F,18)
PW=700
def fit(im,w):
    if im.width!=w: im=im.resize((w,round(im.height*w/im.width)),Image.LANCZOS)
    return im
def zoom(im,s): return im.resize((round(im.width*s),round(im.height*s)),Image.LANCZOS)
rows=[
 ("① 迷你条与底栏整簇等宽",
  "旧：胶囊自己再吃一道 dockSide，右端比整簇短 25dp",
  fit(Image.open("shots/_dockcmp.png").convert("RGB"),PW),
  "新：留白只由父级给，两条边对齐",
  fit(Image.open("shots/fix_01_settings_dark.png").convert("RGB").crop((0,1000,720,1280)),PW)),
 ("② 滑到底继续上滑不再弹回",
  "旧：过冲 + 回弹凑成反向意图，底栏摊回满宽",
  fit(Image.open("shots/old_light_bottom.png").convert("RGB").crop((0,1040,720,1280)),PW),
  "新：越界与松手都不采样，保持收起",
  fit(Image.open("shots/fix_14_light_bottom.png").convert("RGB").crop((0,1040,720,1280)),PW)),
 ("③ 顶栏不再模糊正文",
  "旧：半透明底 + 10dp blur，滚上来的板块标题糊成灰雾",
  fit(zoom(Image.open("shots/tc_11_discover1.png").convert("RGB").crop((0,0,720,150)),1.0),PW),
  "新：页色走到不透明，同一位置只剩清晰内容",
  fit(zoom(Image.open("shots/fix_08_discover2.png").convert("RGB").crop((0,0,720,150)),1.0),PW)),
]
CAP=28; ROWT=34; GAP=16; LEFT=24; PAD=16
width=LEFT*2+PW*2+GAP
heights=[ROWT+CAP+max(r[2].height,r[4].height)+PAD for r in rows]
out=Image.new("RGB",(width,sum(heights)+PAD),(14,14,17)); d=ImageDraw.Draw(out)
y=PAD
for r,h in zip(rows,heights):
    d.text((LEFT,y+4),r[0],fill=(255,255,255),font=f_row); y+=ROWT
    x=LEFT
    for cap,im,isold in ((r[1],r[2],True),(r[3],r[4],False)):
        d.text((x+2,y),("旧包 1417 · " if isold else "新包 1516 · ")+cap,
               fill=(150,200,255) if isold else (120,235,170),font=f_tag)
        out.paste(im,(x,y+CAP)); x+=im.width+GAP
    y+=CAP+max(r[2].height,r[4].height)+PAD
out.save("shots/fix_deliver.png"); print(out.size)
