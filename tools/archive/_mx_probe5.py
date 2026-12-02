from PIL import Image
im = Image.open('D:/kaifa/gt_listen/shots/mx_01_settings.png').convert('RGB')
y=738
xs=[x for x in range(0,720) if sum(im.getpixel((x,y)))<720]
print('sep span', xs[0], xs[-1])
# section title baseline: find dark rows between 400..470
for y2 in range(440,480):
    row=[im.getpixel((x,y2)) for x in range(60,120)]
    if min(sum(p) for p in row) < 700: print('titlepx y', y2, min(row, key=lambda p: sum(p)))