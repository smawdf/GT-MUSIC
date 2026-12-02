from PIL import Image
for src, dst in (("shots/nav_src_dark3.png","shots/nav_src_zoom_dark.png"), ("shots/nav_src_light2.png","shots/nav_src_zoom_light.png")):
    im = Image.open(src); w,h = im.size
    c = im.crop((0, h-230, w, h)); c = c.resize((c.width*2, c.height*2), Image.LANCZOS); c.save(dst)
