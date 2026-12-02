from PIL import Image
im = Image.open('D:/kaifa/gt_listen/shots/meilox_discover.png').convert('RGB')
w, h = im.size
print('size', w, h)
for y in range(h-170, h, 8):
    row = [im.getpixel((x, y)) for x in range(0, w, 60)]
    print(y, [round(0.2126*r+0.7152*g+0.0722*b) for r, g, b in row])
print('--- vertical x=360')
for y in range(h-200, h, 4):
    print(y, im.getpixel((360, y)))
print('--- vertical x=680')
for y in range(h-200, h, 4):
    print(y, im.getpixel((680, y)))
