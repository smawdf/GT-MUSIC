from PIL import Image
im = Image.open('D:/kaifa/gt_listen/shots/mode_00_home.png')
box = (400, 380, 720, 480)
im.crop(box).resize((640, 200), Image.LANCZOS).save('D:/kaifa/gt_listen/shots/_mode_switch_zoom.png')
print('ok')
