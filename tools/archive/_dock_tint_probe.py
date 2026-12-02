from PIL import Image
import colorsys, json

RECTS = {
  "indicator": (60, 1160, 200, 1210),   # 选中块（首页）区
  "mid":       (250, 1160, 330, 1210),  # 中间空白玻璃
  "fab":       (600, 1175, 660, 1215),  # 搜索圆钮
}
FILES = [
  ("dt_00_before_discover", "旧包 · FIRESTARTER"),
  ("dt_03_home",            "新包 · FIRESTARTER"),
  ("dt_05_blue_home",       "新包 · 隔岸(女版)"),
  ("dt_06_dark_blue",       "新包 深色 · 隔岸"),
]
def mean(im, box):
    px = im.crop(box).convert("RGB").resize((1,1), Image.LANCZOS).getpixel((0,0))
    return px
for name, label in FILES:
    im = Image.open(f"shots/{name}.png").convert("RGB")
    out = {}
    for k, box in RECTS.items():
        r,g,b = mean(im, box)
        h,l,s = colorsys.rgb_to_hls(r/255,g/255,b/255)
        out[k] = f"#{r:02X}{g:02X}{b:02X} hue={h*360:5.1f} sat={s:.2f} lum={l:.2f}"
    print(label, json.dumps(out, ensure_ascii=False, indent=1))
