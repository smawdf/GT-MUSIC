from PIL import Image, ImageChops
a=Image.open('shots/_probe_a.png').convert('RGB'); b=Image.open('shots/_probe_b.png').convert('RGB')
print('probe A px(20,20)', a.getpixel((20,20)), 'B', b.getpixel((20,20)))
d=ImageChops.difference(a,b); print('full bbox', d.getbbox())
