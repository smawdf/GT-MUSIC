from PIL import Image, ImageDraw, ImageFont

F_BOLD='C:/Windows/Fonts/msyhbd.ttc'; F_REG='C:/Windows/Fonts/msyh.ttc'
def f(p,s): return ImageFont.truetype(p,s)

def ink_of(im, box):
    """选中图标笔色：块内挑「有色相」的像素（max-min>28）再取最暗 15% 的均值"""
    c=im.crop(box).convert('RGB'); px=list(c.getdata())
    colored=[p for p in px if max(p)-min(p)>28]
    if not colored: colored=px
    colored.sort(key=lambda p:p[0]*0.299+p[1]*0.587+p[2]*0.114)
    k=max(1,len(colored)//7); sel=colored[:k]
    return '#%02X%02X%02X'%tuple(round(sum(p[i] for p in sel)/k) for i in range(3))

ROWS=[
 ('MeiloX / Glasmio · 同一台模拟器实测','选中格吃封面主色（玄鸟 橄榄绿），玻璃本体不动','shots/mx_01_launch.png',(40,1100,700,1210),(100,1112,158,1170)),
 ('GT Listen · 隔岸(女版)','封面 #2EC9E4 青 → 选中格与图标同色相','shots/dt_71_lan.png',(40,1104,700,1206),(96,1112,158,1170)),
 ('GT Listen · FIRESTARTER','封面 #E42E65 玫红 → 换歌换色，600ms 缓出','shots/dt_72_fire.png',(40,1104,700,1206),(96,1112,158,1170)),
]
ZW,pad=1400,44
canvas_w=ZW+pad*2
strips=[]
for t,n,p,bx,ibx in ROWS:
    im=Image.open(p).convert('RGB')
    st=im.crop(bx)
    h=int(st.height*ZW/st.width)
    strips.append((t,n,st.resize((ZW,h),Image.LANCZOS),ink_of(im,ibx)))
H=136+sum(80+h+30 for _,_,_,(t,n,st,dummy) in [] ) if False else 136+sum(80+s[2].height+30 for s in strips)
canvas=Image.new('RGB',(canvas_w,H),(247,247,249)); d=ImageDraw.Draw(canvas)
d.text((pad,30),'底栏选中态：只染选中的那一格', font=f(F_BOLD,46), fill=(28,28,30))
d.text((pad,90),'MeiloX 源码 GlassBottomBar.kt:1089  tint = if (selected) accent else content —— 玻璃保持中性，颜色只落在选中项', font=f(F_REG,23), fill=(105,108,114))
y=136
for t,n,st,ink in strips:
    d.text((pad,y),t, font=f(F_BOLD,30), fill=(28,28,30))
    d.text((pad+d.textlength(t,font=f(F_BOLD,30))+20,y+5),n, font=f(F_REG,23), fill=(105,108,114))
    lab='图标 '+ink
    d.text((canvas_w-pad-d.textlength(lab,font=f(F_BOLD,27)),y+4),lab, font=f(F_BOLD,27), fill=(28,28,30))
    y+=80
    canvas.paste(st,(pad,y)); y+=st.height+30
canvas.save('shots/dt_deliver2.png')
print('ok',canvas.size)
