from PIL import Image
im = Image.open(r"D:/kaifa/gt_listen/shots/nav_new_10.png")
w,h=im.size
c=im.crop((0,h-230,w,h)); c=c.resize((c.width*2,c.height*2), Image.LANCZOS)
c.save(r"D:/kaifa/gt_listen/shots/nav_new_zoom10.png")