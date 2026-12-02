from PIL import Image
files = ['shots/mesh_v3_a.png','shots/mesh_seq_0.png','shots/mesh_seq_1.png','shots/mesh_seq_2.png']
ims = [Image.open(f).convert('RGB').crop((0,96,720,1280)).resize((240,395)) for f in files]
out = Image.new('RGB',(240*len(ims),395),(0,0,0))
for i,im in enumerate(ims): out.paste(im,(i*240,0))
out.save('shots/_mesh_strip.png'); print(out.size)

