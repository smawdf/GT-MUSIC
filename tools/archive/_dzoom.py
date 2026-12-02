from PIL import Image
im = Image.open('shots/dither_0.png').convert('RGB')
im.crop((20,480,220,640)).resize((800,640), Image.NEAREST).save('shots/_dither_zoom.png')
print('ok')
