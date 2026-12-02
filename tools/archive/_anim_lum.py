import glob, os
from PIL import Image
files = sorted(glob.glob(r"D:/kaifa/gt_listen/shots/anim_frames/f_*.png"))
rows = []
for f in files:
    im = Image.open(f).convert("RGB").resize((72,128))
    px = list(im.getdata())
    n = len(px)
    mean = sum((r+g+b)/3 for r,g,b in px)/n
    dark = sum(1 for r,g,b in px if (r+g+b)/3 < 8)/n
    rows.append((os.path.basename(f), round(mean,1), round(dark*100,1)))
for r in rows:
    print(r[0], r[1], str(r[2])+"%")
