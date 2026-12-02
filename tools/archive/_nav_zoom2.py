from PIL import Image
im = Image.open(r"D:/kaifa/gt_listen/shots/nav_new_03.png")
w,h = im.size
crop = im.crop((0, h-230, w, h))
crop = crop.resize((crop.width*2, crop.height*2), Image.LANCZOS)
crop.save(r"D:/kaifa/gt_listen/shots/nav_new_zoom2.png")
print(crop.size)
