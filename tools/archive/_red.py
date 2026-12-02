
from PIL import Image
im = Image.open(r"D:/kaifa/gt_listen/shots/nav_lib_red.png").convert("RGB")
c = im.crop((20,1110,700,1260)); c=c.resize((c.width*2,c.height*2), Image.LANCZOS)
c.save(r"D:/kaifa/gt_listen/shots/zoom_red.png")
# report any strong red pixels in dock band
reds=[(x,y,im.getpixel((x,y))) for y in range(1110,1260,10) for x in range(20,700,10) if (lambda p: p[0]>150 and p[1]<110 and p[2]<110)(im.getpixel((x,y)))]
print("red count", len(reds), reds[:6])

