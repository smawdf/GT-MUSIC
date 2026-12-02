from PIL import Image
im = Image.open(r"D:/kaifa/gt_listen/shots/nav_now.png")
top = 960
crop = im.crop((0, top, im.width, im.height))
crop = crop.resize((crop.width*2, crop.height*2), Image.LANCZOS)
crop.save(r"D:/kaifa/gt_listen/shots/nav_zoom.png")
print(crop.size)
