from PIL import Image
def m(p,box):
    im=Image.open(p).convert('RGB').crop(box)
    d=list(im.getdata()); n=len(d)
    return tuple(round(sum(x[i] for x in d)/n,1) for i in range(3))
old='shots/ab_old_set_light.png'; new='shots/ab_new_set_light.png'
pts={'胶囊左内侧':(60,1180,90,1220),'胶囊中上':(300,1160,420,1175),'胶囊正中':(300,1195,420,1215),'胶囊右下':(560,1255,620,1270),'胶囊外白纸':(300,1120,420,1130)}
for k,box in pts.items():
    print(k, m(old,box), m(new,box))
