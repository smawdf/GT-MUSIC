from PIL import Image, ImageDraw, ImageFont
F = ImageFont.truetype(r"C:/Windows/Fonts/msyh.ttc", 28)
FS = ImageFont.truetype(r"C:/Windows/Fonts/msyh.ttc", 21)
PW, CROPY, GAP = 440, 230, 22
BG, FG, MUTED, ACC = (22,22,24), (245,245,247), (160,160,168), (255,72,80)

def dock(path):
    im = Image.open(path).convert("RGB"); w,h = im.size
    c = im.crop((0, h-CROPY, w, h))
    return c.resize((PW, int(c.height*PW/c.width)), Image.LANCZOS)

cols = ["改前", "源码还原 · 第一版", "源码还原 · 最终"]
rows = [
    ("深色", ["shots/nav_new_10.png", "shots/nav_src_dark2.png", "shots/nav_src_dark3.png"]),
    ("浅色", ["shots/nav_after_light.png", "shots/nav_src_dark.png", "shots/nav_src_light2.png"]),
]
notes = [
    "透镜 white α0.16 + 描边\n宽 = 槽位 − 8、图标 22dp",
    "透镜 white α0.10、宽 = tab 宽、图标 28dp\n但未选中仍用 dockIdle 的灰",
    "未选中改回 content（纯黑/纯白）\n标签 selected ? Bold : SemiBold",
]
ph = dock(rows[0][1][0]).height
ref = Image.open("shots/_dock_meilox_01.png").convert("RGB")
refW = PW*3 + GAP*2
ref = ref.resize((refW, int(ref.height*refW/ref.width)), Image.LANCZOS)

W = PW*3 + GAP*4
H = 78 + 2*(34 + ph + 76) + 44 + ref.height + 26
out = Image.new("RGB", (W, H), BG); d = ImageDraw.Draw(out)
d.text((GAP,18), "底栏选中态：照 GlassBottomBar.kt 还原（底栏 2x 裁切）", font=F, fill=FG)
y = 78
for name, paths in rows:
    d.text((GAP, y), name, font=FS, fill=ACC); y += 34
    for i, p in enumerate(paths):
        x = GAP + i*(PW+GAP)
        out.paste(dock(p), (x, y))
        d.text((x+4, y+10) if False else (x+4, y-ph-2), "", font=FS, fill=MUTED)
    y += ph
    for i, n in enumerate(notes):
        x = GAP + i*(PW+GAP)
        for j, line in enumerate(n.split("\n")):
            d.text((x+2, y+4+j*28), line, font=FS, fill=MUTED)
    y += 76
d.text((GAP, y), "参照：MeiloX 原版实机（52 高 × tab 宽、α0.10 白/黑、28dp 图标、content 未选中、accent 选中）", font=FS, fill=MUTED)
y += 44
out.paste(ref, (GAP, y))
out.save("shots/nav_source_faithful.png")
print(out.size)
