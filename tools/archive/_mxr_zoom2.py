from PIL import Image
for src,out in [("shots/mxr_10_launch.png","shots/_mxr_10_zoom.png"),("shots/mxr_11_scrolled.png","shots/_mxr_11_zoom.png")]:
    im = Image.open(src).convert("RGB")
    crop = im.crop((0, 1040, 720, 1280))
    crop = crop.resize((crop.width*2, crop.height*2), Image.LANCZOS)
    crop.save(out)
    print(out, crop.size)
