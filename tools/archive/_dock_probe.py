from PIL import Image
im = Image.open(r'D:/kaifa/gt_listen/shots/_run_shelf4.png').convert('RGB')
im.crop((0, 1800, 1440, 2560)).save(r'D:/kaifa/gt_listen/shots/_dock_strip.png')
print('ok')