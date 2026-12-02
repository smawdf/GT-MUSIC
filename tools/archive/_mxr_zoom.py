from PIL import Image
for src,out in [("shots/mxr_00_launch.png","shots/_mxr_00_zoom.png"),("shots/mxr_01_scrolled.png","shots/_mxr_01_zoom.png")]:
    im = Image.open(src).convert("RGB")
    crop = im.crop((0, 1060, 720, 1280))
    crop = crop.resize((crop.width*2, crop.height*2), Image.LANCZOS)
    crop.save(out)
    print(out, crop.size)
