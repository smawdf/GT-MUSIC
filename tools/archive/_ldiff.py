from PIL import Image, ImageChops
a=Image.open('shots/mesh_light_0.png').convert('RGB'); b=Image.open('shots/mesh_light_1.png').convert('RGB')
d=ImageChops.difference(a,b).convert('L'); px=list(d.get_flattened_data())
print('mean',round(sum(px)/len(px),2),'max',max(px))

