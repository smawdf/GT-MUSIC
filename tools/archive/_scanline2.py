from PIL import Image
A=Image.open('shots/ab_old_set_light.png').convert('L')
B=Image.open('shots/ab_new_set_light.png').convert('L')
for y in (1200, 1215, 1240):
    ra=[A.getpixel((x,y)) for x in range(34,96,4)]
    rb=[B.getpixel((x,y)) for x in range(34,96,4)]
    print('y',y)
    print('  old',ra)
    print('  new',rb)
