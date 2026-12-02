"""回声 vs 酷我：同一个关键词，两个源各能给多少本书。

用来回答「去掉酷我行不行」——不看感觉，看两边的书目总量和可播性。
"""

import json
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
    'Chrome/131.0 Mobile Safari/537.36'
)
KWS = ['单田芳', '三国', '相声', '郭德纲', '岳飞传', '白眉大侠', '刘兰芳', '水浒']


def get_json(url):
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    with urllib.request.urlopen(req, timeout=15) as resp:
        body = resp.read().decode('utf-8', 'replace')
    try:
        return json.loads(body)
    except Exception:
        import ast

        return ast.literal_eval(body)


def echo(kw):
    q = urllib.parse.quote(kw)
    d = get_json('https://m.mekui.com/api/search/ecms?page=1&pageSize=1&keyword=%s' % q)
    total = (d.get('data') or {}).get('total')
    return int(total or 0)


def kuwo(kw):
    q = urllib.parse.quote(kw)
    d = get_json('http://search.kuwo.cn/r.s?all=%s&ft=album&itemset=web_2013'
                 '&client=kt&pn=0&rn=10&rformat=json&encoding=utf8' % q)
    return int(d.get('TOTAL') or d.get('SHOW') or 0)


def main():
    print('%-10s %10s %10s' % ('关键词', '回声(部)', '酷我(张专辑)'))
    for kw in KWS:
        try:
            e = echo(kw)
        except Exception as exc:  # noqa: BLE001
            e = 'ERR %s' % str(exc)[:20]
        try:
            k = kuwo(kw)
        except Exception as exc:  # noqa: BLE001
            k = 'ERR %s' % str(exc)[:20]
        print('%-10s %10s %10s' % (kw, e, k))


if __name__ == '__main__':
    main()
