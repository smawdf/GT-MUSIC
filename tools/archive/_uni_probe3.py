from PIL import Image
def hx(p): return "#%02X%02X%02X" % p
def s(path, pts):
    im = Image.open(path).convert("RGB")
    print("==", path, im.size)
    for name,(x,y) in pts.items():
        print("   %-10s %s" % (name, hx(im.getpixel((x,y)))))
s("shots/uni2_light_settings2.png", {"page":(20,300),"card":(600,520),"iconplate":(95,380),"title":(180,362)})
s("shots/uni2_dark_settings2.png", {"page":(20,300),"card":(600,520),"iconplate":(95,380)})
s("shots/uni2_light_search.png", {"page":(20,700),"chip":(70,352),"field":(360,236),"all":(60,280)})
s("shots/uni2_dark_search.png", {"page":(20,700),"chip":(70,352),"field":(360,236)})
s("shots/uni_03_search.png", {"page":(20,700),"chip":(70,352),"field":(360,236)})