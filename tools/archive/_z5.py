
from PIL import Image
names=["discover","shelf","settings"]
ims=[Image.open(r"D:/kaifa/gt_listen/shots/navD_tab_%s.png"%n).convert("RGB") for n in names]
# crop dock strips and stack
strips=[]
for im in ims:
    c=im.crop((30,1120,690,1255)); strips.append(c.resize((c.width,c.height), Image.LANCZOS))
W=strips[0].width; H=strips[0].height
out=Image.new("RGB",(W,H*3),(255,255,255))
for i,s in enumerate(strips): out.paste(s,(0,i*H))
out=out.resize((W*2,H*6), Image.LANCZOS)
out.save(r"D:/kaifa/gt_listen/shots/navD_tabs.png"); print(out.size)

