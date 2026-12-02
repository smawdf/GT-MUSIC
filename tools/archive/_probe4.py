from PIL import Image
for src in ("shots/nav_src_light2.png","shots/nav_src_dark3.png"):
    im = Image.open(src).convert("RGB")
    print(src, im.size)
    for y in (1170, 1180):
        row = [(x, im.getpixel((x,y))[0]) for x in range(30, 700, 10)]
        print(" ", y, row[:26])
    print("  label px", im.getpixel((132,1206)), "icon px", im.getpixel((150,1150)))
