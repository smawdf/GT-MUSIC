
from PIL import Image
im = Image.open(r"D:/kaifa/gt_listen/shots/nav_lib_01.png").convert("RGB")
print("mini row y=1103:", [im.getpixel((x,1103)) for x in (120,200,300,420,520)])
im2 = Image.open(r"D:/kaifa/gt_listen/shots/nav_lib_02_dark.png").convert("RGB")
print("dark mini y=1103:", [im2.getpixel((x,1103)) for x in (120,200,300,420,520)])

