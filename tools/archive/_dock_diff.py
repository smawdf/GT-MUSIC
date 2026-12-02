from PIL import Image, ImageChops
import statistics, colorsys
a=Image.open("shots/dt_30_home_tab.png").convert("RGB")
b=Image.open("shots/dt_32_home_lan.png").convert("RGB")
box=(38,1140,540,1240)   # 底栏药丸（不含右侧圆钮）
ca,cb=a.crop(box),b.crop(box)
d=ImageChops.difference(ca,cb)
px=list(d.getdata())
mean=tuple(sum(p[i] for p in px)/len(px) for i in range(3))
mx=max(max(p) for p in px)
print("mean diff RGB", [round(v,2) for v in mean], "max channel diff", mx)
# 各自均值
for name,im in (("fire",ca),("lan",cb)):
    px=list(im.getdata())
    m=tuple(sum(p[i] for p in px)/len(px) for i in range(3))
    h,l,s=colorsys.rgb_to_hls(*[v/255 for v in m])
    print(name, "#%02X%02X%02X"%tuple(int(round(v)) for v in m), "hue=%.1f sat=%.2f lum=%.2f"%(h*360,s,l))
