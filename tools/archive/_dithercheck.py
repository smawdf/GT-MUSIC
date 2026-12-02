from PIL import Image, ImageChops, ImageStat
a = Image.open('shots/dither_0.png').convert('RGB').crop((0,96,720,1280))
b = Image.open('shots/dither_1.png').convert('RGB').crop((0,96,720,1280))
d = ImageChops.difference(a,b)
st = ImageStat.Stat(d)
print('mean', round(sum(st.mean)/3,3), 'max', max(st.extrema[i][1] for i in range(3)), 'bbox', d.getbbox())
# 色带检查：取背景竖条，看相邻色阶跳变
import collections
strip = a.crop((0,300,720,320))
cols = collections.Counter()
for y in range(strip.height):
    for x in range(strip.width):
        cols[strip.getpixel((x,y))]+=1
print('distinct colors in strip', len(cols))
