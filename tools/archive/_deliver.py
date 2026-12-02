from PIL import Image, ImageDraw, ImageFont
items = [
    ('shots/mesh_01_play.png', '改前：模糊光斑（静态）'),
    ('shots/mesh_play_0.png',  '现在：色浆网格  t=0'),
    ('shots/mesh_play_1.png',  't + 3s'),
    ('shots/mesh_play_2.png',  't + 6s'),
]
CW, CH = 300, 470
font = ImageFont.truetype('C:/Windows/Fonts/msyh.ttc', 17)
out = Image.new('RGB', (CW*4 + 10*3, CH + 34), (24, 24, 26))
for i, (f, label) in enumerate(items):
    im = Image.open(f).convert('RGB')
    im = im.crop((0, 96, 720, 1280)).resize((CW, CH))
    x = i * (CW + 10)
    out.paste(im, (x, 30))
    d = ImageDraw.Draw(out)
    d.text((x + 6, 6), label, font=font, fill=(240, 240, 240))
out.save('shots/mesh_deliver.png')
print(out.size)

