"""Crop the bottom dock band out of a 1080x1920 screenshot and upscale it,
so the liquid-glass material can be judged at 1:1 instead of squinting at a
downscaled preview."""
import sys
from PIL import Image

src, out, x0, x1, y0, y1, scale = (
    sys.argv[1],
    sys.argv[2],
    int(sys.argv[3]),
    int(sys.argv[4]),
    int(sys.argv[5]),
    int(sys.argv[6]),
    float(sys.argv[7]),
)

im = Image.open(src).convert("RGB")
box = im.crop((x0, y0, x1, y1))
w, h = box.size
box = box.resize((int(w * scale), int(h * scale)), Image.LANCZOS)
box.save(out)
print(f"{src} -> {out}  src_size={im.size}  crop=({x0},{y0},{x1},{y1})  out={box.size}")
