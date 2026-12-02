"""可播性探测：区分「完整音频」与「酷我试听残片」。

关键事实（实测）：VIP/付费专辑只放 181521 字节的试听片，
免费专辑的完整单回在 15–30MB。所以扩库必须先过这道筛子。

对每本候选抽 3 回（首/中/尾），四链路取最大体积。
"""

import json
import re
import sys
import urllib.parse
import urllib.request

UA = 'Mozilla/5.0'
TRIAL_BYTES = 181521  # 酷我试听片固定长度


def get(u, timeout=10):
    r = urllib.request.Request(u, headers={'User-Agent': UA})
    with urllib.request.urlopen(r, timeout=timeout) as x:
        return x.read()


def size_of(url):
    try:
        r = urllib.request.Request(url, headers={'User-Agent': UA})
        with urllib.request.urlopen(r, timeout=12) as x:
            n = x.headers.get('Content-Length')
            return int(n) if n and n.isdigit() else 0
    except Exception:
        return 0


def chain_best(rid):
    best = 0
    q = urllib.parse.quote(
        'user=0&corp=kuwo&p2p=1&type=convert_url_with_sign&br=bitrate'
        '&source=kwplayer_ar_5.1.0.0_B_jiakong_vh.apk&rid=%s' % rid)
    try:
        raw = get('http://mobi.kuwo.cn/mobi.s?f=kuwo&q=' + q).decode('utf-8', 'replace')
        m = re.search(r'"url"\s*:\s*"([^"]+)"', raw)
        if m:
            best = max(best, size_of(m.group(1)))
    except Exception:
        pass
    for fmt in ('mp3', 'aac'):
        try:
            body = get('http://antiserver.kuwo.cn/anti.s?type=convert_url&format=%s'
                       '&response=url&rid=MUSIC_%s' % (fmt, rid)).decode(
                           'utf-8', 'replace').strip()
            if body.startswith('http'):
                best = max(best, size_of(body))
        except Exception:
            pass
    return best


def classify(rows):
    """返回 (状态, 样本详情)。"""
    detail = []
    for e in rows:
        n = chain_best(e['rid'])
        detail.append((e.get('no', 0), n))
    full = [n for _, n in detail if n > TRIAL_BYTES * 2]
    if len(full) == len(detail) and detail:
        return 'FULL', detail
    if not full:
        return 'VIP', detail
    return 'PART', detail


def main():
    src = json.load(open('tools/data/_expand_totals.json', encoding='utf-8'))
    pool = [m for m in src if m['total'] >= 50]
    print('待探测 %d 本（>=50 回）...\n' % len(pool))

    out = []
    for i, m in enumerate(pool, 1):
        aid = m['albumId']
        cache = 'tools/data/_book_%s.json' % aid
        try:
            eps = json.load(open(cache, encoding='utf-8'))['episodes']
        except Exception:
            eps = None
        if not eps:
            out.append(dict(m, status='NO_DATA', samples=[]))
            print('%2d. %-9s %-5s %-30s 曲目未抓' %
                  (i, aid, m['total'], m['album'][:28]))
            continue
        picks = [eps[0], eps[len(eps) // 2], eps[-1]]
        status, detail = classify(picks)
        out.append(dict(m, status=status, samples=detail))
        mark = {'FULL': 'OK  ', 'PART': '部分', 'VIP': 'VIP '}[status]
        szs = ' '.join('%dM' % (n // 1048576) for _, n in detail)
        print('%2d. [%s] %-9s %-5s %-30s %s' %
              (i, mark, aid, m['total'], m['album'][:28], szs))

    json.dump(out, open('tools/data/_expand_playable.json', 'w', encoding='utf-8'),
              ensure_ascii=False, indent=1)
    ok = [m for m in out if m['status'] == 'FULL']
    print('\n完整可播: %d 本 / 共 %d 本' % (len(ok), len(out)))
    for m in ok:
        print('  %-9s %-5d %s' % (m['albumId'], m['total'], m['album'][:40]))


if __name__ == '__main__':
    sys.exit(main())
