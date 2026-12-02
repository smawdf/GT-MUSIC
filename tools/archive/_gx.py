from PIL import Image
im = Image.open(r"D:/kaifa/gt_listen/shots/gx_02_expanded_dark.png").convert("RGB")
# dock tabs row y ~1240, inside pill between x 60..600
for (x,y,label) in [(200,1240,"dock-left"),(300,1240,"dock-mid"),(500,1240,"dock-right"),(200,1180,"above-dock"),(200,1120,"mini"),(500,1120,"mini-right"),(660,1170,"search")]:
    print(label, im.getpixel((x,y)))
