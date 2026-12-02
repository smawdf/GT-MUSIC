from PIL import Image
im = Image.open(r"D:/kaifa/gt_listen/shots/nav_new_03.png").convert("RGB")
px = im.load()
w,h = im.size
def lum(x,y):
    r,g,b = px[x,y]; return (r*299+g*587+b*114)/1000
# 沿 y 找底栏与迷你条的水平范围：扫描 x 找亮度跳变
def row_profile(y, x0=0, x1=None):
    x1 = x1 or w
    vals=[round(lum(x,y),1) for x in range(x0,x1)]
    return vals
# 1) 底栏竖直范围：在 x=90（胶囊左侧内部）扫 y
print("y profile x=90")
prev=None
for y in range(1080, 1240, 2):
    v = lum(90,y)
    if prev is None or abs(v-prev) > 6:
        print("  y",y,round(v,1))
    prev = v
# 2) 透镜水平范围：透镜中线 y=1155
print("lens row y=1155")
row = [(x, round(lum(x,1155),1)) for x in range(180, 620)]
# 打印跳变点
prev = None
for x,v in row:
    if prev is None or abs(v-prev) > 4:
        print("  x",x,v)
    prev = v
# 3) 内部平均：底栏空白处（首页左内边距）、迷你条空白处
def avg(x0,y0,x1,y1):
    s=0;n=0
    for x in range(x0,x1):
        for y in range(y0,y1):
            s+=lum(x,y);n+=1
    return round(s/n,1)
print("dock flat  ", avg(60,1130,84,1160))
print("mini flat  ", avg(560,1040,620,1060))
print("page near  ", avg(20,1090,40,1110))
print("fab flat   ", avg(600,1200,640,1220))
