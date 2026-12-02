
from PIL import Image
for src in ["navC_no.png","navC_yes.png"]:
    im = Image.open(r"D:/kaifa/gt_listen/shots/"+src).convert("RGB")
    c = im.crop((30,1120,690,1255)); c=c.resize((c.width*2,c.height*2), Image.LANCZOS)
    c.save(r"D:/kaifa/gt_listen/shots/z_"+src)
    print("z_"+src)
# sample indicator vs bar interior
im = Image.open(r"D:/kaifa/gt_listen/shots/navC_no.png").convert("RGB")
print("light bar", im.getpixel((400,1180)), "indicator", im.getpixel((115,1180)))
im2 = Image.open(r"D:/kaifa/gt_listen/shots/navC_yes.png").convert("RGB")
print("dark bar", im2.getpixel((400,1180)), "indicator", im2.getpixel((115,1180)))

