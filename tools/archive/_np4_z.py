
from PIL import Image
for n in (28,30,32):
    im=Image.open("D:/kaifa/gt_listen/shots/_np4f/%03d.png"%n).convert("RGB")
    im.crop((0,60,720,420)).resize((2160,1080), Image.LANCZOS).save("D:/kaifa/gt_listen/shots/_np4_f%d.png"%n)
print("ok")
