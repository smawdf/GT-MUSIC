from PIL import Image, ImageDraw, ImageFont
import os

ROOT = 'D:/kaifa/gt_listen'
SH = os.path.join(ROOT, 'shots')
FONT = ImageFont.truetype('C:/Windows/Fonts/msyh.ttc', 26)
FONT_S = ImageFont.truetype('C:/Windows/Fonts/msyh.ttc', 20)

ITEMS = [
    ('am2_01_settings.png', '设置目录 · iOS 分组卡'),
    ('am2_06_rules.png', '音源链路 · 版本/来源/白名单'),
    ('am2_04_about.png', '关于 · 自建库一行不再折行'),
    ('am2_02_cache.png', '我的缓存 · 滑块与占用'),
    ('am2_07_search.png', '搜索 · 62dp 折叠顶栏'),
    ('am2_16_allbooks.png', '全部书目 · 标题两行截断'),
    ('am2_14_shelf_books.png', '书库 · 分段控件'),
    ('am2_18_sheet.png', '选集抽屉 · 44dp 字形动作'),
    ('am2_11_disc_books.png', '发现 · 听书模式'),
]

CW, CH = 340, 604
PAD, GAP, CAP = 26, 18, 44
cols, rows = 3, 3
W = PAD * 2 + cols * CW + (cols - 1) * GAP
H = PAD * 2 + rows * (CH + CAP) + (rows - 1) * GAP + 70
canvas = Image.new('RGB', (W, H), (24, 24, 26))
d = ImageDraw.Draw(canvas)
d.text((PAD, 18), 'GT Listen · 全站 Apple Music 化（阶段 3 实机验收）', font=FONT, fill=(245, 245, 247))

for i, (name, cap) in enumerate(ITEMS):
    path = os.path.join(SH, name)
    im = Image.open(path).convert('RGB').resize((CW, CH), Image.LANCZOS)
    c = i % cols
    r = i // cols
    x = PAD + c * (CW + GAP)
    y = 70 + PAD + r * (CH + CAP + GAP)
    canvas.paste(im, (x, y))
    d.rectangle([x - 1, y - 1, x + CW, y + CH], outline=(70, 70, 74))
    d.text((x, y + CH + 12), cap, font=FONT_S, fill=(200, 200, 205))

out = os.path.join(SH, 'am2_deliver.png')
canvas.save(out)
print(out, canvas.size)
