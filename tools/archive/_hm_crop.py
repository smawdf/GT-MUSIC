from PIL import Image
S='D:/kaifa/gt_listen/shots/'
def crop(src,box,scale,out):
    im=Image.open(S+src).convert('RGB').crop(box)
    im=im.resize((im.width*scale,im.height*scale),Image.LANCZOS)
    im.save(S+out); print(out, im.size)
crop('hm_light_home.png',(0,1118,720,1258),2,'hm_dock_light_zoom.png')
crop('hm_music_dark.png',(0,1118,720,1258),2,'hm_dock_dark_zoom.png')
crop('hm_music_dark.png',(0,1010,720,1110),3,'hm_mini_zoom.png')
crop('hm_light_home.png',(0,1010,720,1110),3,'hm_mini_light_zoom.png')
