from PIL import Image, ImageDraw, ImageFont
open_times=['1.46','1.52','1.56','1.60','1.66','1.74','1.90','2.30']
close_times=['1.46','1.52','1.58','1.64','1.72','1.90']
W=240; pad=6; lab=22; rowlab=30; title=46
opens=[Image.open(f'shots/_o_{i}.png').convert('RGB') for i in range(len(open_times))]
closes=[Image.open(f'shots/_c_{i}.png').convert('RGB') for i in range(len(close_times))]
h=int(opens[0].height*W/opens[0].width)
cols=max(len(opens),len(closes))
Wtot=cols*W+(cols+1)*pad
Htot=title+rowlab+(h+lab)*2+2*pad
out=Image.new('RGB',(Wtot,Htot),(18,18,20)); d=ImageDraw.Draw(out)
font=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc',26); fsm=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc',17); fr=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc',19)
d.text((pad,8),'GT Listen 播放页 · 展开 / 收起（同一个弹簧 300，临界阻尼）',font=font,fill=(255,255,255))
def row(y, ims, times, name):
    d.text((pad,y),name,font=fr,fill=(150,200,255))
    for i,(im,t) in enumerate(zip(ims,times)):
        x=pad+i*(W+pad)
        out.paste(im.resize((W,h)),(x,y+rowlab)); d.text((x+2,y+rowlab+h+2),t+'s',font=fsm,fill=(200,200,205))
row(title, opens, open_times, 'A. 点迷你条展开：背景接管 → 容器从胶囊长大 → 内容 0.3–0.9 淡入')
row(title+rowlab+h+lab+pad, closes, close_times, 'B. 返回收起：内容先淡出 → 容器缩回胶囊 → 背景让位')
out.save('shots/sheet_open_close.png'); print(out.size)