from PIL import Image
def z(p,box=(40,1120,240,1290)):
    return Image.open(p).convert('RGB').crop(box).resize((800,680), Image.LANCZOS)
pairs = [('shots/gl_light3.png','shots/dock_light_a.png','LIGHT'),('shots/gl_dark_home3.png','shots/dock_dark_a.png','DARK')]
for i,(a,b,_) in enumerate(pairs):
    z(a).save('shots/_zz_%d_a.png'%i); z(b).save('shots/_zz_%d_b.png'%i)
out = Image.new('RGB',(800*2+10, 680*2+10),(255,0,255))
for i in range(2):
    out.paste(Image.open('shots/_zz_%d_a.png'%i),(0,i*(680+10)))
    out.paste(Image.open('shots/_zz_%d_b.png'%i),(810,i*(680+10)))
out.save('shots/_dock_before_after.png')
print(out.size)
