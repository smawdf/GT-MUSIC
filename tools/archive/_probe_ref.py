from PIL import Image
for name in ['meilox_02','meilox_01','_ref_dock2']:
    try:
        im = Image.open('shots/%s.png'%name)
        print(name, im.size)
    except Exception as e:
        print(name, 'ERR', e)
