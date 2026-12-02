"""候选池回数探测：对已采集的 albumId 逐个拿 TOTAL（回数）。

接口对深分页有随机空返回，所以每页都要重试；这里只用前几页拿到 TOTAL 即可。
输出 tools/data/_expand_totals.json，按回数降序。
"""

import ast
import concurrent.futures as cf
import json
import sys
import time
import urllib.request

UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0'
URL = (
    'http://search.kuwo.cn/r.s?stype=album&albumid=%s&rn=10&pn=%d'
    '&rformat=json&encoding=utf8&vipver=1'
)


def get(u, timeout=12):
    r = urllib.request.Request(u, headers={'User-Agent': UA})
    with urllib.request.urlopen(r, timeout=timeout) as resp:
        return resp.read().decode('utf-8', 'replace')


def total_of(aid, tries=5):
    for pn in range(0, 4):
        for _ in range(tries):
            try:
                d = ast.literal_eval(get(URL % (aid, pn)))
            except Exception:
                time.sleep(0.12)
                continue
            lst = d.get('abslist') or []
            tot = int(float(d.get('TOTAL') or 0))
            if lst and tot:
                return tot
            time.sleep(0.12)
    return 0


def main():
    src = json.load(open('tools/data/_expand_candidates.json', encoding='utf-8'))
    print('候选 %d 个，开始探测回数...' % len(src))

    def work(m):
        return dict(m, total=total_of(m['albumId']))

    out = []
    with cf.ThreadPoolExecutor(max_workers=6) as ex:
        for i, m in enumerate(ex.map(work, src), 1):
            out.append(m)
            if i % 40 == 0:
                print('  %d/%d' % (i, len(src)))

    out.sort(key=lambda x: -x['total'])
    json.dump(out, open('tools/data/_expand_totals.json', 'w', encoding='utf-8'),
              ensure_ascii=False, indent=1)

    big = [m for m in out if m['total'] >= 50]
    print('\n>=50 回: %d 本；>=100 回: %d 本' %
          (len(big), len([m for m in out if m['total'] >= 100])))
    print('\n%-10s %-6s %-36s %s' % ('albumId', '回数', '专辑', '主讲'))
    for m in out[:40]:
        print('%-10s %-6d %-36s %s' %
              (m['albumId'], m['total'], m['album'][:34], m['artist'][:16]))


if __name__ == '__main__':
    sys.exit(main())
