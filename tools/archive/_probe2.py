from PIL import Image
im = Image.open("shots/nav_src_dark.png").convert("RGB")
w,h = im.size
for y in (1150, 1180, 1210):
    vals = [(x, im.getpixel((x,y))) for x in range(40, 660, 20)]
    print(y, vals)
