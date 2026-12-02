from PIL import Image
def distinct(p, box):
    im = Image.open(p).convert('RGB').crop(box)
    return len(set(im.getdata()))
for p in ['shots/mesh_play_0.png','shots/dither_0.png']:
    print(p, 'left-strip', distinct(p,(0,300,90,1000)), 'bottom-strip', distinct(p,(0,1150,720,1270)))
