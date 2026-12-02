# -*- coding: utf-8 -*-
from PIL import Image
src = "D:/kaifa/gt_listen/shots/_dbg_row.png"
im = Image.open(src)
im.crop((130, 300, 260, 350)).save("D:/kaifa/gt_listen/shots/_tpl_softtheme.png")   # 软件主题
im.crop((130, 690, 330, 735)).save("D:/kaifa/gt_listen/shots/_tpl_playstyle.png")   # 播放界面样式
print("ok")
