from PIL import Image
im = Image.open('D:/kaifa/gt_listen/shots/mx_01_settings.png').convert('RGB')
for y in [680,684,688,692]:
    xs=[x for x in range(0,720) if sum(im.getpixel((x,y)))<250]
    print(y, (xs[0], xs[-1]) if xs else None)
# glyph bbox: light gray pixels 200..235 in x 60..130, y 660..710
pts=[(x,y) for y in range(660,712) for x in range(60,132) if 195<=im.getpixel((x,y))[0]<=240]
if pts:
    print('glyph bbox', min(p[0] for p in pts), max(p[0] for p in pts), min(p[1] for p in pts), max(p[1] for p in pts))