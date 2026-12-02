"""扩库终筛：只保留 pay=0（免费可全播）的专辑。

实测结论（酷我 albuminfo）：
  pay=0   完整音频可播，单回 15–30MB，artist 多为官方账号（如「单田芳3016226」）
  pay=255 VIP 只放 181521 字节试听片，第三方发行商（鞍山广播评书&…、鸿达以太&…）
所以 pay 是比「回数」更硬的判据，必须先筛 pay 再看回数。
"""

import json
import re
import sys
import urllib.request

UA = 'Mozilla/5.0'
INFO = ('http://search.kuwo.cn/r.s?stype=albuminfo&albumid=%s'
        '&vipver=1&encoding=utf8&rformat=json')


def field(raw, key):
    m = re.search(r"'%s'\s*:\s*'?([^,'}]*)'?" % re.escape(key), raw)
    return (m.group(1).strip() if m else '')


def info(aid):
    try:
        raw = urllib.request.urlopen(
            urllib.request.Request(INFO % aid, headers={'User-Agent': UA}),
            timeout=12).read().decode('utf-8', 'replace')
    except Exception:
        return None
    return {
        'albumId': aid,
        'pay': field(raw, 'pay'),
        'album': field(raw, 'album'),
        'artist': field(raw, 'artist'),
        'company': field(raw, 'company'),
        'cover': field(raw, 'hts_img'),
        'total': int(field(raw, 'songnum') or 0),
    }


def main():
    src = json.load(open('tools/data/_expand_totals.json', encoding='utf-8'))
    pool = [m for m in src if m['total'] >= 30]
    print('候选中 >=30 回：%d 本，逐个查 pay...\n' % len(pool))

    rows = []
    for i, m in enumerate(pool, 1):
        d = info(m['albumId'])
        if not d:
            continue
        d['total'] = d['total'] or m['total']
        rows.append(d)
        if i % 20 == 0:
            print('  %d/%d' % (i, len(pool)))

    free = [d for d in rows if d['pay'] == '0']
    free.sort(key=lambda d: -d['total'])

    print('\n免费可播（pay=0）：%d 本' % len(free))
    print('%-9s %-5s %-38s %s' % ('albumId', '回数', '专辑', '主讲'))
    for d in free:
        print('%-9s %-5d %-38s %s' %
              (d['albumId'], d['total'], d['album'][:36].replace('&nbsp;', ' '),
               d['artist'][:18].replace('&nbsp;', ' ')))

    json.dump(free, open('tools/data/_expand_free.json', 'w', encoding='utf-8'),
              ensure_ascii=False, indent=1)
    print('\n已写 tools/data/_expand_free.json')


if __name__ == '__main__':
    sys.exit(main())
