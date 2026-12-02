from PIL import Image
def crop(src,dst,box,scale=2):
    im = Image.open(src).convert('RGB').crop(box)
    im = im.resize((im.width*scale, im.height*scale), Image.LANCZOS)
    im.save(dst)
crop('shots/dock_light_a.png','shots/_dock_light_z.png',(40,1140,690,1295))
crop('shots/dock_dark_a.png','shots/_dock_dark_z.png',(40,1140,690,1295))
# 上下一拼
a = Image.open('shots/_dock_light_z.png'); b = Image.open('shots/_dock_dark_z.png')
out = Image.new('RGB',(a.width, a.height+b.height+8),(255,0,255))
out.paste(a,(0,0)); out.paste(b,(0,a.height+8))
out.save('shots/_dock_both.png')
print(out.size)
