import os
from PIL import Image, ImageDraw
d = r'D:/kaifa/gt_listen/android/app/src/main/res/drawable'
os.makedirs(d, exist_ok=True)
S = 384  # 4x 超采样，缩到 96 边缘才干净
img = Image.new('RGBA', (S, S), (0, 0, 0, 0))
dr = ImageDraw.Draw(img)
dr.ellipse((16, 16, S - 16, S - 16), fill=(255, 255, 255, 255))
# 负空间三角：白色圆里挖出背景色的播放键
dr.polygon([(S * 0.40, S * 0.31), (S * 0.40, S * 0.69), (S * 0.72, S * 0.50)], fill=(0, 0, 0, 0))
out = img.resize((96, 96), Image.LANCZOS)
p = os.path.join(d, 'ic_stat_gt_listen.png')
out.save(p)
im = Image.open(p)
px = list(im.convert('RGBA').getdata())
opaque = sum(1 for r, g, b, a in px if a > 200)
print(p, im.size, im.mode, 'opaque_ratio=%.3f' % (opaque / (96 * 96)))
print('center', im.convert('RGBA').getpixel((48, 48)), 'edge', im.convert('RGBA').getpixel((48, 10)), 'corner', im.convert('RGBA').getpixel((2, 2)))