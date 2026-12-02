
from PIL import Image
for src in ["navD_no.png","navD_yes.png"]:
    im = Image.open(r"D:/kaifa/gt_listen/shots/"+src).convert("RGB")
    c = im.crop((30,1120,690,1255)); c=c.resize((c.width*2,c.height*2), Image.LANCZOS)
    c.save(r"D:/kaifa/gt_listen/shots/z_"+src); print("z_"+src, im.getpixel((115,1180)), im.getpixel((400,1180)))

