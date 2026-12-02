from PIL import Image
for name in ("shots/nav_now.png", "shots/nav_new_10.png"):
    im = Image.open(name).convert("RGB")
    w, h = im.size
    print(name, im.size)
    # 底栏大致 y：从底部往上 130..70；先扫一列找胶囊上下边界
    for y in range(h-170, h-40, 10):
        row = [im.getpixel((x, y)) for x in range(70, 660, 40)]
        print(y, row)
