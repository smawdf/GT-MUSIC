from PIL import Image
im = Image.open('shots/_s2_f3.png')
im.crop((0,300,720,900)).resize((1080,900)).save('shots/_s2_zoom.png')
print('ok')