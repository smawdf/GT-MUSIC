from PIL import Image, ImageDraw, ImageFont
times=['1.44s','1.50s','1.54s','1.58s','1.62s','1.68s','1.76s','2.00s']
W=230; pad=6; lab=22; rowlab=28; title=46
def load(pre): return [Image.open(f'shots/{pre}{i}.png').convert('RGB') for i in range(8)]
opens=load('_o4_'); closes=load('_c4_')
h=int(opens[0].height*W/opens[0].width)
cols=8; Wtot=cols*W+(cols+1)*pad; Htot=title+rowlab+(h+lab)*2+pad
out=Image.new('RGB',(Wtot,Htot),(18,18,20)); d=ImageDraw.Draw(out)
font=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc',25); fsm=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc',16); fr=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc',18)
d.text((pad,8),'GT Listen 播放页 · 展开 / 收起（同一弹簧 stiffness 300 / dampingRatio 1）',font=font,fill=(255,255,255))
def row(y, ims, name):
    d.text((pad,y),name,font=fr,fill=(150,200,255))
    for i,(im,t) in enumerate(zip(ims,times)):
        x=pad+i*(W+pad); out.paste(im.resize((W,h)),(x,y+rowlab)); d.text((x+2,y+rowlab+h+2),t,font=fsm,fill=(200,200,205))
row(title, opens, 'A. 展开：背景接管 → 容器从迷你条胶囊长到全屏 → 内容 0.3-0.9 淡入')
row(title+rowlab+h+lab, closes, 'B. 收起：内容淡出 → 容器缩回胶囊 → 背景让位')
out.save('shots/sheet_open_close2.png'); print(out.size)