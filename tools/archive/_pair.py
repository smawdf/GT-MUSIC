from PIL import Image
def z(p,box=(16,1108,704,1300),s=2):
    im=Image.open(p).convert('RGB').crop(box)
    return im.resize((im.width*s,im.height*s), Image.LANCZOS)
a=z('shots/ab_old_set_light.png'); b=z('shots/ab_new_set_light.png')
out=Image.new('RGB',(a.width, a.height*2+8),(255,0,255))
out.paste(a,(0,0)); out.paste(b,(0,a.height+8)); out.save('shots/_pair_fresh_1.png')
print(out.size)
