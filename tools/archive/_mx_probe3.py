from PIL import Image
im = Image.open('D:/kaifa/gt_listen/shots/mx_01_settings.png').convert('RGB')
for y in [686, 782, 878, 975]:
    xs = [x for x in range(0, 720) if sum(im.getpixel((x,y))) < 700]
    print(y, (xs[0], xs[-1], len(xs)) if xs else None, [im.getpixel((x,y)) for x in (xs[:3] if xs else [])])
# column profile of glyph column near x 86 on row 686
print([ (x, im.getpixel((x,686))) for x in range(70,120,4) ])