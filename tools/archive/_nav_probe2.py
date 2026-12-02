from PIL import Image
im = Image.open(r"D:/kaifa/gt_listen/shots/nav_new_02.png")
w,h = im.size
box = (0, h-215, w, h)
crop = im.crop(box).resize(((box[2]-box[0])*2, (box[3]-box[1])*2), Image.LANCZOS)
crop.save(r"D:/kaifa/gt_listen/shots/nav_new_zoom.png")
# 采样：迷你条内部、胶囊内部、透镜内部
def avg(x0,y0,x1,y1):
    px = im.load(); n=0; s=0
    for x in range(x0,x1):
        for y in range(y0,y1):
            r,g,b = px[x,y][:3]; s += (r+g+b)/3; n+=1
    return round(s/n,1)
print("mini inside ", avg(200,1040,420,1060))
print("dock inside ", avg(200,1150,420,1170))
print("lens inside ", avg(105,1160,150,1180))
print("page bg     ", avg(20,700,60,760))
