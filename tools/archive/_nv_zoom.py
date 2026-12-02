
from PIL import Image
im = Image.open("D:/kaifa/gt_listen/shots/nv_00.png").convert("RGB")
im.crop((10,1020,220,1110)).resize((840,360), Image.NEAREST).save("D:/kaifa/gt_listen/shots/nv_00_mini_left.png")
im.crop((20,1140,700,1270)).resize((1360,260), Image.NEAREST).save("D:/kaifa/gt_listen/shots/nv_00_dock.png")
# 扫描底栏竖向像素，找 dock 胶囊与透镜边界
for x in (60, 130, 200):
    col = [(y, im.getpixel((x,y))) for y in range(1140, 1275)]
    print("x=",x, col[::6])
