from PIL import Image, ImageStat
im = Image.open("shots/meilox_player.png").convert("L")
w,h = im.size
band = (140, 820)
cols=[]
for x in range(w):
    strip = im.crop((x, band[0], x+1, band[1]))
    cols.append(ImageStat.Stat(strip).stddev[0])
mx = max(cols)
edges=[x for x in range(1,w) if (cols[x-1]<18)!=(cols[x]<18)]
print("max stddev", round(mx,1))
print("cols over 20:", [x for x in range(w) if cols[x]>20][:5], "...", [x for x in range(w) if cols[x]>20][-5:])
# 同一招找上下边界
rows=[]
for y in range(h):
    strip = im.crop((0, y, w, y+1))
    rows.append(ImageStat.Stat(strip).stddev[0])
