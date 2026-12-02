
from PIL import Image
for src in ["nav_lib_b_no.png","nav_lib_b_yes.png"]:
    im = Image.open(r"D:/kaifa/gt_listen/shots/"+src).convert("RGB")
    c = im.crop((20,1110,700,1260)); c = c.resize((c.width*2,c.height*2), Image.LANCZOS)
    c.save(r"D:/kaifa/gt_listen/shots/zoom_"+src)
    print("zoom_"+src)

