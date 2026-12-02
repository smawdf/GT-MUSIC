from PIL import Image
im = Image.open('D:/kaifa/gt_listen/shots/mx_01_settings.png').convert('RGB')
print('size', im.size)
for y in [425, 640, 780, 900]:
    xs = [x for x in range(0, 720) if sum(im.getpixel((x,y))) < 450]
    print(y, 'dark xs head', xs[:8])
for pt in [(86,640),(100,640),(140,640),(60,640),(600,640),(360,600)]:
    print(pt, im.getpixel(pt))
print('bg', im.getpixel((10,600)))
print('cardstrip', [im.getpixel((x,600)) for x in range(28,44)])