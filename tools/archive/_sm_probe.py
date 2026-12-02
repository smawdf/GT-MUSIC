from PIL import Image
for i in range(1,7):
    f="shots/w_0%d.png"%i
    im=Image.open(f).convert("RGB")
    # 封面区域：取 (300,200)-(500,700) 一块的方差，空白占位方差≈0
    box=im.crop((250,180,820,1000)).resize((40,40)); px=list(box.getdata())
    m=sum(px[k][0] for k in range(len(px)))/len(px)
    var=sum((px[k][0]-m)**2 for k in range(len(px)))/len(px)
    print(f,"coverVar=%.0f"%var)
