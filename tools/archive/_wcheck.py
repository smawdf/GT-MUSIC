from PIL import Image
im=Image.open("shots/fix_01_settings_dark.png").convert("RGB")
W,H=im.size; px=im.load()
def span(y, thr=10):
    base=px[4,y]
    cols=[x for x in range(W) if max(abs(px[x,y][i]-base[i]) for i in range(3))>thr]
    return (cols[0],cols[-1]) if cols else None
for y in (1020,1040,1060,1100,1150,1170,1200):
    print(y, span(y), px[360,y])
