from PIL import Image
im = Image.open(r'D:/kaifa/gt_listen/shots/mp_14_qq_playing.png').convert('RGB')
w,h = im.size
px = im.load()
# find white-ish pixels in band y 1800..2300
minx,maxx,miny,maxy = 99999,-1,99999,-1
for y in range(1800, 2300, 2):
    for x in range(0, w, 2):
        r,g,b = px[x,y]
        if r>235 and g>235 and b>235:
            minx=min(minx,x); maxx=max(maxx,x); miny=min(miny,y); maxy=max(maxy,y)
print(w,h,minx,maxx,miny,maxy, (minx+maxx)//2, (miny+maxy)//2)