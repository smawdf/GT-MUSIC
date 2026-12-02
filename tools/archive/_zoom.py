from PIL import Image
im = Image.open('D:/kaifa/gt_listen/shots/glass_home.png').convert('RGB')
im.crop((0, 1050, 720, 1280)).resize((1440, 460), Image.LANCZOS).save('D:/kaifa/gt_listen/shots/_glass_zoom.png')
print('ok')
