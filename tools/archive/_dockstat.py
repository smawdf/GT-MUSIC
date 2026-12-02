from PIL import Image
def mean(im, box):
    px = im.convert('RGB').crop(box)
    d = list(px.get_flattened_data()) if hasattr(px,'get_flattened_data') else list(px.getdata())
    n=len(d); return tuple(round(sum(p[i] for p in d)/n,1) for i in range(3))
ref = Image.open('shots/_ref_dock2.png')   # 1440x600, 2x
our = Image.open('shots/dock_light_a.png') # 720x1280, 1x
# 参照：胶囊左内侧（避开首页图标与文字）
print('ref pill interior', mean(ref,(120,350,190,420)))
print('ref pill top edge', mean(ref,(300,330,700,344)))
print('ref pill bottom edge', mean(ref,(300,545,700,558)))
print('ref lens', mean(ref,(430,380,530,420)))
# 我们：胶囊左内侧（首页图标在 x~180? 用 x 60..120）
print('our pill interior', mean(our,(70,1160,130,1200)))
print('our pill top edge', mean(our,(150,1148,330,1156)))
print('our pill bottom edge', mean(our,(150,1272,330,1280)))
