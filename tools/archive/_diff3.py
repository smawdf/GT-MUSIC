from PIL import Image, ImageChops
fs=['shots/mesh_play_0.png','shots/mesh_play_1.png','shots/mesh_play_2.png']
ims=[Image.open(f).convert('RGB') for f in fs]
for i in range(2):
    d=ImageChops.difference(ims[i],ims[i+1]).convert('L'); px=list(d.get_flattened_data())
    print(i,'mean',round(sum(px)/len(px),2),'max',max(px))

