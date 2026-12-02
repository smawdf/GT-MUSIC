from PIL import Image
im = Image.open(r'D:/kaifa/gt_listen/shots/_emu_cur.png').convert('RGB')
im.crop((0, 44, 745, 1392)).save(r'D:/kaifa/gt_listen/shots/emu_play_warm.png')
print('ok')
