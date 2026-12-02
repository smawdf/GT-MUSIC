from PIL import Image, ImageChops, ImageStat
def z(p,box=(16,1108,704,1300),s=2):
    im=Image.open(p).convert('RGB').crop(box)
    return im.resize((im.width*s,im.height*s), Image.LANCZOS)
a=z('shots/ab_old_set_light.png'); b=z('shots/ab_new_set_light.png')
out=Image.new('RGB',(a.width, a.height*2+8),(255,0,255))
out.paste(a,(0,0)); out.paste(b,(0,a.height+8)); out.save('shots/_pair_fresh_2.png')
A=Image.open('shots/ab_old_set_light.png').convert('RGB'); B=Image.open('shots/ab_new_set_light.png').convert('RGB')
d=ImageChops.difference(A,B); st=ImageStat.Stat(d)
print('mean',[round(x,2) for x in st.mean])
