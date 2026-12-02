"""lib/palette.dart 的 CoverSampler 逐行复刻（离线批量算 palette 用）。

常量与桶规则必须与 lib/palette.dart 完全一致：分桶 key、过滤阈值、
三档饱和度公式、色相间隔 40°。改一边必须同步另一边，否则离线兜底色
与运行时采样色会出现可见跳色。
"""

import colorsys

SIDE = 64
HUE_GAP = 40.0


def _clamp(v, lo, hi):
    return lo if v < lo else (hi if v > hi else v)


def _rgb2hsv(r, g, b):
    rf, gf, bf = r / 255.0, g / 255.0, b / 255.0
    mx = max(rf, gf, bf)
    mn = min(rf, gf, bf)
    d = mx - mn
    h = 0.0
    if d != 0:
        if mx == rf:
            h = ((gf - bf) / d) % 6
        elif mx == gf:
            h = (bf - rf) / d + 2
        else:
            h = (rf - gf) / d + 4
        h *= 60
        if h < 0:
            h += 360
    return h, (0.0 if mx == 0 else d / mx), mx


def _hsv2rgb(h, s, v):
    h = ((h % 360) + 360) % 360
    c = v * s
    x = c * (1 - abs((h / 60) % 2 - 1))
    m = v - c
    if h < 60:
        r, g, b = c, x, 0
    elif h < 120:
        r, g, b = x, c, 0
    elif h < 180:
        r, g, b = 0, c, x
    elif h < 240:
        r, g, b = 0, x, c
    elif h < 300:
        r, g, b = x, 0, c
    else:
        r, g, b = c, 0, x
    return (round((r + m) * 255), round((g + m) * 255), round((b + m) * 255))


def _hex(hsv):
    r, g, b = _hsv2rgb(*hsv)
    return '#%02X%02X%02X' % (r, g, b)


def _tier_base(f):
    return _hex((f[1], _clamp(f[2] * 0.42, 0.055, 0.130), 0.982))


def _tier_deep(f):
    return _hex((f[1], _clamp(f[2] * 0.45, 0.090, 0.185), 0.955))


def _tier_accent(f):
    return _hex((f[1], _clamp(f[2] * 2.60, 0.680, 0.800), 0.895))


def _tier_base2(f):
    return _hex((f[1], _clamp(f[2] * 0.62, 0.105, 0.260), 0.978))


def _tier_deep2(f):
    return _hex((f[1], _clamp(f[2] * 0.72, 0.165, 0.340), 0.948))


def _hue_gap2(a, b):
    d = abs(a - b) % 360
    return 360 - d if d > 180 else d


def pick(rgba):
    """rgba: 64*64*4 字节。无有效像素返回 None。"""
    acc = {}
    for i in range(0, len(rgba) - 3, 4):
        r, g, b = rgba[i], rgba[i + 1], rgba[i + 2]
        h, s, v = _rgb2hsv(r, g, b)
        if v < 0.12 or v > 0.97 or s < 0.10:
            continue
        k = (int(h // 15)) * 10000 + int(s * 4) * 100 + int(v * 3)
        e = acc.setdefault(k, [0.0, 0.0, 0.0, 0.0, 0.0])
        e[0] += r
        e[1] += g
        e[2] += b
        e[3] += 1
        e[4] += s
    if not acc:
        return None

    scored = []
    for e in acc.values():
        n = e[3]
        if n == 0:
            continue
        h, s, _ = _rgb2hsv(round(e[0] / n), round(e[1] / n), round(e[2] / n))
        scored.append([n * (1 + e[4] / n), h, s])
    if not scored:
        return None
    scored.sort(key=lambda x: -x[0])

    fams = []
    for cand in scored:
        if len(fams) >= 3:
            break
        if all(_hue_gap2(f[1], cand[1]) >= HUE_GAP for f in fams):
            fams.append(cand)
    if not fams:
        return None

    f1 = fams[0]
    f2 = fams[1] if len(fams) > 1 else None
    f3 = fams[2] if len(fams) > 2 else None

    out = {
        'base': _tier_base(f1),
        'deep': _tier_deep(f1),
        'accent': _tier_accent(f1),
    }
    if f2:
        out['base2'] = _tier_base2(f2)
        out['deep2'] = _tier_deep2(f2)
        out['accent2'] = _tier_accent(f2)
    if f3:
        out['base3'] = _tier_base2(f3)
        out['deep3'] = _tier_deep2(f3)
        out['accent3'] = _tier_accent(f3)
    return out


def pick_from_file(path):
    from PIL import Image
    im = Image.open(path).convert('RGBA')
    im = im.resize((SIDE, SIDE), Image.BILINEAR)
    return pick(im.tobytes())
