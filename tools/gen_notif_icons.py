"""生成通知卡片的自定义按钮图标（白色单色 PNG，五档密度）。

为什么不用现成的：media control 的图标是 androidIcon 里的资源名，由
AudioService.getResourceId() 在 app 包里按名字找。audio_service 自带的
audio_service_stop.png 是一块全不透明纯白方块，落到卡片侧边槽就是个白块；
这里自己画四个：心形（空心=未收藏 / 实心=已收藏）、循环三态、随机播放。

输出到 android/app/src/main/res/drawable-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/，
24dp 基准 = 24/36/48/72/96 px。图标一律白色 + alpha，交系统着色。
"""

import os

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFont

DP = 24.0
SS = 6  # 超采样倍数，缩到目标尺寸时做抗锯齿
DENSITIES = {
    "mdpi": 24,
    "hdpi": 36,
    "xhdpi": 48,
    "xxhdpi": 72,
    "xxxhdpi": 96,
}
OUT_ROOT = os.path.join("android", "app", "src", "main", "res")


def _canvas(px):
    return Image.new("L", (px * SS, px * SS), 0)


def _heart_polygon(cx, cy, scale):
    """经典心形参数方程，返回像素坐标点列。"""
    pts = []
    for i in range(360):
        t = 2 * np.pi * i / 360
        x = 16 * np.sin(t) ** 3
        y = 13 * np.cos(t) - 5 * np.cos(2 * t) - 2 * np.cos(3 * t) - np.cos(4 * t)
        pts.append((cx + x * scale, cy - y * scale))
    return pts


def _heart(mask, filled, stroke=1.9):
    w, h = mask.size
    k = w / DP
    # 24dp 画布上留 5dp 呼吸：心宽约 14dp（原先 9.6dp，通知栏里显得只有一半大）
    scale = 0.44 * k  # 16 单位半宽 → 约 7.0dp 半宽
    cx, cy = 12.0 * k, 13.1 * k
    draw = ImageDraw.Draw(mask)
    draw.polygon(_heart_polygon(cx, cy, scale), fill=255)
    if not filled:
        inner = scale * (1.0 - 2 * stroke / (2 * 16 * 0.30)) if False else scale * 0.80
        cut = Image.new("L", (w, h), 0)
        ImageDraw.Draw(cut).polygon(_heart_polygon(cx, cy, inner), fill=255)
        mask.paste(ImageChops.subtract(mask, cut), (0, 0))


def _ring_mask(w, h, r_in, r_out, gap_from, gap_to):
    """圆环位图，角度用「y 轴向上」的数学角，gap 区间切掉。"""
    k = w / DP
    yy, xx = np.mgrid[0:h, 0:w]
    dx = (xx + 0.5) / k - 12.0
    dy = 12.0 - (yy + 0.5) / k
    r = np.hypot(dx, dy)
    ang = np.degrees(np.arctan2(dy, dx)) % 360.0
    keep = (r >= r_in) & (r <= r_out)
    if gap_from < gap_to:
        keep &= ~((ang >= gap_from) & (ang <= gap_to))
    else:
        keep &= ~((ang >= gap_from) | (ang <= gap_to))
    arr = (keep * 255).astype(np.uint8)
    return Image.fromarray(arr, mode="L")


def _tri(draw, tip, back, half, k):
    """在 tip 处画一个等腰三角箭头，轴线 tip→back。"""
    tip = np.array(tip, dtype=float)
    back = np.array(back, dtype=float)
    axis = (tip - back) / (np.linalg.norm(tip - back) or 1.0)
    nrm = np.array([-axis[1], axis[0]])
    base = tip - axis * 3.6
    p1 = base + nrm * half
    p2 = base - nrm * half
    draw.polygon([tuple(tip * k), tuple(p1 * k), tuple(p2 * k)], fill=255)


def _repeat(mask, one=False):
    """循环：一段圆环 + 箭头；单回循环在圆心叠一个 1。"""
    w, h = mask.size
    k = w / DP
    ring = _ring_mask(w, h, 7.4, 10.4, -14.0, 44.0)
    mask.paste(ImageChops.lighter(mask, ring), (0, 0))
    draw = ImageDraw.Draw(mask)
    # 箭头接在 44° 那一端，沿逆时针方向指出去
    rad = np.radians(44.0)
    p = np.array([12.0 + 9.0 * np.cos(rad), 12.0 - 9.0 * np.sin(rad)])
    tangent = np.array([-np.sin(rad), -np.cos(rad)])
    _tri(draw, p + tangent * 3.8, p, 3.2, k)
    if one:
        font = _font(int(9.2 * k))
        draw.text((11.9 * k, 12.5 * k), "1", font=font, fill=255, anchor="mm")


def _list_play(mask):
    """顺序连播：三条列表线 + 右侧播放三角。比裸循环箭头更容易读成「按顺序放」。"""
    w, h = mask.size
    k = w / DP
    draw = ImageDraw.Draw(mask)
    lw = int(round(2.2 * k))
    for y in (6.2, 12.0, 17.8):
        draw.line([(3.2 * k, y * k), (13.2 * k, y * k)], fill=255, width=lw)
    draw.polygon(
        [(21.2 * k, 12.0 * k), (15.4 * k, 8.2 * k), (15.4 * k, 15.8 * k)],
        fill=255,
    )


def _shuffle(mask):
    """随机：两条交叉箭头。"""
    w, h = mask.size
    k = w / DP
    draw = ImageDraw.Draw(mask)
    lw = int(round(2.0 * k))
    for y0, y1 in ((17.0, 7.0), (7.0, 17.0)):
        draw.line(
            [(3.4 * k, y0 * k), (8.6 * k, y0 * k), (15.4 * k, y1 * k), (19.0 * k, y1 * k)],
            fill=255,
            width=lw,
            joint="curve",
        )
        _tri(draw, (21.6, y1), (16.0, y1), 3.0, k)


_FONT_CACHE = {}


def _font(size):
    if size in _FONT_CACHE:
        return _FONT_CACHE[size]
    for name in ("arialbd.ttf", "ARIALBD.TTF", "seguisb.ttf"):
        p = os.path.join(os.environ.get("WINDIR", r"C:\Windows"), "Fonts", name)
        if os.path.exists(p):
            f = ImageFont.truetype(p, size)
            _FONT_CACHE[size] = f
            return f
    f = ImageFont.load_default()
    _FONT_CACHE[size] = f
    return f


def build(name, px):
    mask = _canvas(px)
    if name == "ic_notif_heart":
        _heart(mask, filled=False)
    elif name == "ic_notif_heart_on":
        _heart(mask, filled=True)
    elif name == "ic_notif_repeat_all":
        _repeat(mask)
    elif name == "ic_notif_repeat_one":
        _repeat(mask, one=True)
    elif name == "ic_notif_list_play":
        _list_play(mask)
    elif name == "ic_notif_shuffle":
        _shuffle(mask)
    else:
        raise SystemExit("unknown icon " + name)
    alpha = mask.resize((px, px), Image.LANCZOS)
    img = Image.new("RGBA", (px, px), (255, 255, 255, 0))
    img.putalpha(alpha)
    out = os.path.join(OUT_ROOT, "drawable-" + density, name + ".png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    img.save(out)
    return out


NAMES = [
    "ic_notif_heart",
    "ic_notif_heart_on",
    "ic_notif_repeat_all",
    "ic_notif_repeat_one",
    "ic_notif_list_play",
    "ic_notif_shuffle",
]

if __name__ == "__main__":
    written = []
    for density, px in DENSITIES.items():
        for name in NAMES:
            written.append(build(name, px))
    for p in written:
        print(p.replace(os.sep, "/"), os.path.getsize(p), "B")

    # 预览条：深色底上按 96px 排一行，肉眼确认形状
    pad = 16
    preview = Image.new("RGBA", (len(NAMES) * (96 + pad) + pad, 96 + 2 * pad), (18, 20, 26, 255))
    for i, name in enumerate(NAMES):
        icon = Image.open(os.path.join(OUT_ROOT, "drawable-xxxhdpi", name + ".png"))
        preview.alpha_composite(icon, (pad + i * (96 + pad), pad))
    os.makedirs("shots", exist_ok=True)
    preview.save(os.path.join("shots", "_notif_icons_preview.png"))
    print("preview shots/_notif_icons_preview.png")
