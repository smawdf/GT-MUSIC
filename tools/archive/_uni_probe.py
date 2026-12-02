
from PIL import Image
def px(p, pts):
    im = Image.open(p).convert('RGB')
    for name,(x,y) in pts:
        print(f"{p.split('/')[-1]:22s} {name:16s} ({x},{y}) = #{'%02X%02X%02X'%im.getpixel((x,y))}")
px('D:/kaifa/gt_listen/shots/uni_03_search.png', [
  ('page_bg',(30,900)), ('chip_plain',(100,630)), ('chip_plain2',(200,713)),
  ('chip_sel',(60,450)), ('field',(600,333)), ('bigTitle_light',(60,230))])
px('D:/kaifa/gt_listen/shots/uni_02_settings.png', [
  ('page_bg',(20,200)), ('card',(360,380)), ('icon_slab',(92,375)), ('row_title',(200,352))])
px('D:/kaifa/gt_listen/shots/uni_01_home.png', [
  ('page_bg',(30,300)), ('mini_bar',(300,1070)), ('dock',(300,1200))])
