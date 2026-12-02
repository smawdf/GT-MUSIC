"""酷我单曲搜索字段探测：看能否绕开需要 CSRF 的 albumInfo。

思路：专辑接口全被 CSRF 挡住，但 `ft=music` 单曲搜索是开放的。
若每条结果都带 rid + 专辑名，就可以「按专辑名聚合」拼出整本集表，
效果等同 albumInfo，还少一次请求。
"""

import ast
import json
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
    'Chrome/131.0 Mobile Safari/537.36'
)


def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    with urllib.request.urlopen(req, timeout=15) as resp:
        return resp.read().decode('utf-8', 'replace')


def parse(body):
    try:
        return json.loads(body)
    except Exception:
        return ast.literal_eval(body)


def main():
    for kw in ['三侠剑 单田芳', '白眉大侠 单田芳']:
        url = ('http://search.kuwo.cn/r.s?all=%s&ft=music&itemset=web_2013'
               '&client=kt&pn=0&rn=6&rformat=json&encoding=utf8'
               % urllib.parse.quote(kw))
        data = parse(get(url))
        print('==', kw, 'TOTAL', data.get('TOTAL'), 'HITMODE', data.get('HITMODE'))
        rows = data.get('abslist') or []
        if rows:
            print('keys:', sorted(rows[0].keys())[:30])
        for r in rows[:6]:
            print('   ', {k: r.get(k) for k in
                          ('MUSICRID', 'SONGNAME', 'ARTIST', 'ALBUM', 'ALBUMID',
                           'DURATION', 'web_albumpic_short')})


if __name__ == '__main__':
    main()
