"""源可用性总表：每个候选站，各自能给到哪一步。

回声 / 酷我 用已知接口；其余候选站只测「首页能不能打开 + 有没有 mp3」，
打不开的直接判定为不可用，不再浪费时间猜路径。
"""

import json
import re
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
)
MOBILE_UA = (
    'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
    'Chrome/131.0 Mobile Safari/537.36'
)
KWS = ['单田芳', '三国', '相声', '郭德纲', '岳飞传', '白眉大侠']


def get(url, ua=UA, accept='*/*'):
    req = urllib.request.Request(url, headers={'User-Agent': ua, 'Accept': accept})
    with urllib.request.urlopen(req, timeout=12) as resp:
        return resp.status, resp.headers.get('Content-Type', ''), resp.read()


def loose(raw):
    body = raw.decode('utf-8', 'replace')
    try:
        return json.loads(body)
    except Exception:
        import ast

        return ast.literal_eval(body)


def echo_total(kw):
    _, _, raw = get(
        'https://m.mekui.com/api/search/ecms?page=1&pageSize=1&keyword=%s'
        % urllib.parse.quote(kw), MOBILE_UA, 'application/json')
    return int((loose(raw).get('data') or {}).get('total') or 0)


def kuwo_total(kw):
    _, _, raw = get(
        'http://search.kuwo.cn/r.s?all=%s&ft=album&itemset=web_2013&client=kt'
        '&pn=0&rn=100&rformat=json&encoding=utf8' % urllib.parse.quote(kw), MOBILE_UA)
    d = loose(raw)
    return int(d.get('total') or 0)


SITES = [
    ('我听评书网 5ips', 'http://www.5ips.net/'),
    ('评书吧 pingshu8', 'http://www.pingshu8.com/'),
    ('评书网 ysts8', 'http://www.ysts8.com/'),
    ('听书网 tingshu8', 'http://www.tingshu8.com/'),
    ('中国评书网', 'http://www.zgpingshu.com/'),
]


def main():
    print('== 覆盖量（回声=部，酷我=张专辑）')
    print('%-8s %8s %8s' % ('关键词', '回声', '酷我'))
    for kw in KWS:
        try:
            e = echo_total(kw)
        except Exception as exc:  # noqa: BLE001
            e = 'ERR'
        try:
            k = kuwo_total(kw)
        except Exception as exc:  # noqa: BLE001
            k = 'ERR'
        print('%-8s %8s %8s' % (kw, e, k))

    print('== 传统评书站（首页可达性 + 是否有 mp3 直链）')
    for name, url in SITES:
        try:
            st, ctype, raw = get(url, UA, 'text/html')
        except Exception as exc:  # noqa: BLE001
            print('%-18s ERR %s' % (name, str(exc)[:50]))
            continue
        body = raw.decode('utf-8', 'replace')
        mp3 = len(re.findall(r'https?://[^\s"\'<>]+\.mp3', body))
        print('%-18s %s %6d 字节 mp3=%d' % (name, st, len(body), mp3))


if __name__ == '__main__':
    main()
