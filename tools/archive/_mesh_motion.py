from PIL import Image, ImageChops
import sys
a=Image.open('shots/mesh_v3_a.png').convert('RGB'); b=Image.open('shots/mesh_v3_b.png').convert('RGB'); c=Image.open('shots/mesh_v3_c.png').convert('RGB')
for x,y,name in [(a,b,'A-B'),(b,c,'B-C')]:
    d=ImageChops.difference(x,y); print(name,'bbox',d.getbbox())
    g=d.convert('L'); px=list(g.get_flattened_data()); print('   mean',round(sum(px)/len(px),2),'max',max(px))
