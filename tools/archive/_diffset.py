from PIL import Image, ImageChops, ImageStat
a=Image.open('shots/ab_old_set_light.png').convert('RGB')
b=Image.open('shots/ab_new_set_light.png').convert('RGB')
d=ImageChops.difference(a,b)
st=ImageStat.Stat(d)
print('mean',[round(x,2) for x in st.mean],'bbox',d.getbbox())
# 找出差异最大的行
import numpy as np
arr=np.asarray(d).sum(axis=2)
rows=arr.sum(axis=1)
idx=rows.argsort()[-8:][::-1]
print('top rows', sorted(idx.tolist()))
cols=arr.sum(axis=0).argsort()[-8:][::-1]
print('top cols', sorted(cols.tolist()))
