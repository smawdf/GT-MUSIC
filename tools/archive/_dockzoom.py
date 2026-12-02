from PIL import Image
im = Image.open('shots/dock_light_a.png').convert('RGB')
im.crop((40,1120,240,1290)).resize((800,680), Image.LANCZOS).save('shots/_dock_zoom_L.png')
im2 = Image.open('shots/dock_dark_a.png').convert('RGB')
im2.crop((40,1120,240,1290)).resize((800,680), Image.LANCZOS).save('shots/_dock_zoom_D.png')
a=Image.open('shots/_dock_zoom_L.png'); b=Image.open('shots/_dock_zoom_D.png')
o=Image.new('RGB',(a.width+b.width+8,a.height),(255,0,255)); o.paste(a,(0,0)); o.paste(b,(a.width+8,0)); o.save('shots/_dock_zoom_both.png')
print(o.size)
