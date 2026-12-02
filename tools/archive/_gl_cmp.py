
from PIL import Image, ImageDraw, ImageFont
import numpy as np
files=[('MeiloX','D:/kaifa/gt_listen/shots/mx_01_launch.png'),
       ('ours OLD (blur14, +18% white)','D:/kaifa/gt_listen/shots/dx_04_light2.png'),
       ('ours NEW (blur2, tint0)','D:/kaifa/gt_listen/shots/gl_01_light_home.png')]
band=(1120,1130+150)
tiles=[]
for name,p in files:
    im=Image.open(p).convert('RGB')
    crop=im.crop((0,band[0],720,band[1]))
    a=np.asarray(crop.convert('L')).astype(float)
    # gradient energy inside dock row
    g=np.abs(np.diff(a,axis=1)).mean()
    tiles.append((name,crop,g))
W=720*2; H=sum(150*2+26 for _ in tiles)
out=Image.new('RGB',(W,H),(255,255,255)); d=ImageDraw.Draw(out)
try: f=ImageFont.truetype('C:/Windows/Fonts/msyh.ttc',20)
except: f=ImageFont.load_default()
y=0
for name,crop,g in tiles:
    d.text((8,y+3),f'{name}   |grad|={g:.2f}',fill=(0,0,0),font=f)
    out.paste(crop.resize((1440,300),Image.LANCZOS),(0,y+26)); y+=326
out.save('D:/kaifa/gt_listen/shots/gl_compare_zoom.png')
print('ok', out.size)
