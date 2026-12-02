from PIL import Image, ImageChops
a=Image.open('shots/_pause_a.png').convert('RGB'); b=Image.open('shots/_pause_b.png').convert('RGB')
d=ImageChops.difference(a.crop((0,150,720,1280)), b.crop((0,150,720,1280)))
print('paused bbox', d.getbbox())
g=d.convert('L'); px=list(g.get_flattened_data()); print('mean',round(sum(px)/len(px),3),'max',max(px))

