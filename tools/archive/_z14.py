from PIL import Image
for src,out in [("shots/fix_14_light_bottom.png","shots/_z14.png"),("shots/fix_13_light_compact.png","shots/_z13.png")]:
    im=Image.open(src).convert("RGB").crop((0,0,720,140))
    im=im.resize((im.width*3,im.height*3),Image.LANCZOS)
    im.save(out)
    px=im.load()
print("ok")
