from PIL import Image
import collections
def distinct(p, box):
    im = Image.open(p).convert('RGB').crop(box)
    c=set()
    for y in range(im.height):
        for x in range(im.width):
            c.add(im.getpixel((x,y)))
    return len(c)
for p in ['shots/mesh_play_0.png','shots/dither_0.png']:
    print(p, distinct(p,(0,300,720,320)))
