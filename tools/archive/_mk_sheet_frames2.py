from PIL import Image, ImageDraw, ImageFont
times=['1.40s','1.46s','1.52s','1.58s','1.64s','1.70s','1.76s','1.82s','1.90s','2.10s']
files=[f'shots/_s2_f{i}.png' for i in range(10)]
W=360
ims=[Image.open(f).convert('RGB') for f in files]
h=int(ims[0].height*W/ims[0].width)
cols=5; rows=2; pad=6; lab=24; title=42
out=Image.new('RGB',(cols*W+(cols+1)*pad, title+rows*(h+lab)+pad), (18,18,20))
d=ImageDraw.Draw(out)
font=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc', 25); fsm=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc', 18)
d.text((pad,8),'GT Listen 播放页展开 · 逐帧（spring 300 / 临界阻尼，0.3–0.9 内容淡入）',font=font,fill=(255,255,255))
for i,(im,lb) in enumerate(zip(ims,times)):
    r,c=divmod(i,cols); x=pad+c*(W+pad); y=title+r*(h+lab+pad)
    out.paste(im.resize((W,h)),(x,y)); d.text((x+4,y+h+2),lb,font=fsm,fill=(200,200,205))
out.save('shots/sheet_frames2.png'); print(out.size)