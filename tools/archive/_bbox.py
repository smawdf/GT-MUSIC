from PIL import Image
im = Image.open(r'D:/kaifa/gt_listen/shots/_emu_cur.png').convert('RGB')
px = im.load()
X0,X1,Y0,Y1 = 876,1684,4,1436
rows=[]
for y in range(Y0,Y1,2):
    cnt=0
    for x in range(X0,X1,3):
        r,g,b = px[x,y]
        if r+g+b < 480: cnt+=1
    rows.append((y,cnt))
# print bands where cnt>3
band=[]
prev=None
for y,c in rows:
    if c>3:
        if prev is None: prev=[y,y]
        else: prev[1]=y
    else:
        if prev: band.append(tuple(prev)); prev=None
if prev: band.append(tuple(prev))
print([b for b in band if b[1]-b[0]>3])
