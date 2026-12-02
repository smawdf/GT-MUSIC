from PIL import Image
fs=['shots/mesh_dark_0.png','shots/mesh_dark_1.png','shots/mesh_dark_2.png']
ims=[Image.open(f).convert('RGB').crop((0,96,720,1280)).resize((260,428)) for f in fs]
out=Image.new('RGB',(260*3,428),(0,0,0))
for i,im in enumerate(ims): out.paste(im,(i*260,0))
out.save('shots/_dark_strip.png'); print(out.size)

