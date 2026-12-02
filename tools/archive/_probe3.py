from PIL import Image
im = Image.open("shots/nav_src_dark2.png").convert("RGB")
for y in (1150, 1180):
    print(y, [(x, im.getpixel((x,y))) for x in range(40, 660, 20)])
