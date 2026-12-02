
from PIL import Image
pairs = [("nav_lib_01.png","nav_lib_light_zoom.png"),("nav_lib_02_dark.png","nav_lib_dark_zoom.png")]
for src,dst in pairs:
    im = Image.open(r"D:/kaifa/gt_listen/shots/"+src).convert("RGB")
    box = (20,1110,700,1260)
    crop = im.crop(box)
    crop = crop.resize((crop.width*2, crop.height*2), Image.LANCZOS)
    crop.save(r"D:/kaifa/gt_listen/shots/"+dst)
    print(dst, crop.size)

