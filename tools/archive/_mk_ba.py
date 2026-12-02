from PIL import Image, ImageDraw, ImageFont
files=[f'shots/_sh_pre{i}.png' for i in range(6)]
labels=['0.30s','0.60s','0.90s','1.00s','2.20s','3.00s']
W=300
ims=[Image.open(f).convert('RGB') for f in files]
h=int(ims[0].height*W/ims[0].width)
cols=6; pad=6; lab=24; title=40
out=Image.new('RGB',(cols*W+(cols+1)*pad, title+h+lab+2*pad), (18,18,20))
d=ImageDraw.Draw(out)
font=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc', 24); fsm=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc', 18)
d.text((pad,8),'展开前后对比：0.3–1.0s 是点击前，2.2s/3.0s 是落定后',font=font,fill=(255,255,255))
for i,(im,lb) in enumerate(zip(ims,labels)):
    x=pad+i*(W+pad); y=title
    out.paste(im.resize((W,h)),(x,y)); d.text((x+4,y+h+2),lb,font=fsm,fill=(200,200,205))
out.save('shots/_sheet_before_after.png'); print(out.size)