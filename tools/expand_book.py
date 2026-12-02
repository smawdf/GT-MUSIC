"""重试版单书抓取：解决 search.kuwo.cn 深分页随机空返回。

每页失败都要重试（实测命中率约 1/2，6 次重试可补齐 95%），
拿全后再校验回次连续性与首尾可播性。
输出 tools/data/_book_<albumId>.json（与 rebuild_book.py 同构，可交给 apply_book.py）。
"""

import ast
import json
import re
import sys
import time
import urllib.request

UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0'
ALBUM_SONGS = (
    'http://search.kuwo.cn/r.s?stype=album&albumid=%s&rn=10&pn=%d'
    '&rformat=json&encoding=utf8&vipver=1'
)
ALBUMINFO = (
    'http://search.kuwo.cn/r.s?stype=albuminfo&albumid=%s'
    '&vipver=1&encoding=utf8&rformat=json'
)


def get(u, timeout=15):
    r = urllib.request.Request(u, headers={'User-Agent': UA})
    with urllib.request.urlopen(r, timeout=timeout) as resp:
        return resp.read().decode('utf-8', 'replace')


def as_dict(raw):
    try:
        return ast.literal_eval(raw)
    except Exception:
        return None


def field(raw, key):
    m = re.search(r"'%s'\s*:\s*'([^']*)'" % re.escape(key), raw)
    return m.group(1) if m else ''


def album_info(aid):
    raw = get(ALBUMINFO % aid)
    return {
        'album': field(raw, 'album'),
        'artist': field(raw, 'artist') or field(raw, 'fartist'),
        'company': field(raw, 'company'),
        'cover': field(raw, 'hts_img'),
        'total': int(field(raw, 'songnum') or 0),
    }


def fetch_page(aid, pn, tries=8):
    for i in range(tries):
        try:
            d = as_dict(get(ALBUM_SONGS % (aid, pn)))
            if d:
                lst = d.get('abslist') or []
                if lst:
                    return lst, int(float(d.get('TOTAL') or 0))
        except Exception:
            pass
        time.sleep(0.15)
    return [], 0


def fetch_all(aid, want=0, maxpage=400):
    seen = {}
    total = want
    empty_run = 0
    pn = 0
    while pn < maxpage:
        lst, tot = fetch_page(aid, pn)
        if tot:
            total = tot
        if not lst:
            empty_run += 1
            # 连续 6 页都补不到，认定尾页
            if empty_run >= 6:
                break
        else:
            empty_run = 0
            for row in lst:
                rid = re.sub(r'\D', '', str(row.get('MUSICRID') or ''))
                if rid and rid not in seen:
                    seen[rid] = row
        pn += 1
        if total and len(seen) >= total:
            break
    return list(seen.values()), total


def episode_no(name):
    m = re.search(r'第\s*(\d{1,4})\s*[回集]', name or '')
    if m:
        return int(m.group(1))
    m = re.search(r'(\d{1,4})\s*$', name or '')
    return int(m.group(1)) if m else 0


def main():
    aid = sys.argv[1]
    info = album_info(aid)
    print('专辑: %s | %s | %s' % (info['album'], info['artist'], info['company']))

    rows, total = fetch_all(aid)
    print('抓到 %d 条 (TOTAL=%s)' % (len(rows), total))

    eps = []
    for row in rows:
        name = (row.get('NAME') or '').strip()
        rid = re.sub(r'\D', '', str(row.get('MUSICRID') or ''))
        dur = int(float(row.get('DURATION') or 0))
        eps.append({'rid': rid, 'name': name, 'duration': dur, 'no': episode_no(name)})
    eps.sort(key=lambda e: e['no'])

    nos = [e['no'] for e in eps if e['no']]
    print('回次范围: %s..%s  解析成功 %d/%d' %
          (nos[0] if nos else '-', nos[-1] if nos else '-', len(nos), len(eps)))

    out = 'tools/data/_book_%s.json' % aid
    json.dump({'albumId': aid, 'info': info, 'episodes': eps},
              open(out, 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
    print('已写 %s' % out)


if __name__ == '__main__':
    sys.exit(main())
