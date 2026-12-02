from PIL import Image, ImageDraw, ImageFont
import sys
W=360
files=[f'shots/_sh_f{i:02d}.png' for i in range(10)]
labels=['1.05s','1.12s','1.19s','1.26s','1.33s','1.40s','1.47s','1.54s','1.61s','1.75s']
ims=[Image.open(f).convert('RGB') for f in files]
h=int(ims[0].height*W/ims[0].width)
cols=5; rows=2
pad=6; lab=26
title=44
out=Image.new('RGB',(cols*W+(cols+1)*pad, title+rows*(h+lab)+pad), (18,18,20))
d=ImageDraw.Draw(out)
try:
    font=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc', 26)
    fsm=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc', 18)
except Exception:
    font=fsm=ImageFont.load_default()
d.text((pad, 8), 'GT Listen 播放页展开 · 逐帧（spring 300, 临界阻尼）', font=font, fill=(255,255,255))
for i,(im,lb) in enumerate(zip(ims,labels)):
    r,c=divmod(i,cols)
    x=pad+c*(W+pad); y=title+r*(h+lab+pad)
    out.paste(im.resize((W,h)),(x,y))
    d.text((x+4, y+h+2), lb, font=fsm, fill=(200,200,205))
out.save('shots/sheet_frames.png')
print(out.size)