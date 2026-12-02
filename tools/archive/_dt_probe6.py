from PIL import Image
boxes = {
 'dock_left(62,1128,92,1152)': (62,1128,92,1152),
 'dock_mid(760?)': (300,1120,340,1140),
 'mini(300,1050,340,1090)': (300,1050,340,1090),
}
def avg(im, box):
    c = im.crop(box).convert('RGB')
    px = list(c.get_flattened_data()) if hasattr(c,'get_flattened_data') else list(c.getdata())
    n=len(px)
    return tuple(round(sum(p[i] for p in px)/n) for i in range(3))
import colorsys
for name in ('dt_42_homeA','dt_63_dark_fire'):
    im = Image.open('shots/%s.png'%name)
    print(name, im.size)
    for k,b in boxes.items():
        r,g,bl = avg(im,b)
        h,l,s = colorsys.rgb_to_hls(r/255,g/255,bl/255)
        print('   %-26s #%02X%02X%02X  hue=%5.1f  L=%.2f S=%.2f'%(k,r,g,bl,h*360,l,s))
