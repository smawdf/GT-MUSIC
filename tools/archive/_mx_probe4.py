from PIL import Image
im = Image.open('D:/kaifa/gt_listen/shots/mx_01_settings.png').convert('RGB')
print([ (x, im.getpixel((x,700))) for x in range(28,48) ])
print([ (x, im.getpixel((x,700))) for x in range(680,700) ])
# separator row: find hairline under 通用 row around y 735
for y in range(720,760):
    p=im.getpixel((300,y))
    if p!=(255,255,255): print('sep y',y,p)