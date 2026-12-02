"""Probe traditional pingshu genre words — only keep the ones that return pingshu."""
import json
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36'
)


def rows(kw, rn=8):
    url = (
        'http://tingshu.kuwo.cn/tingshu/api/search/Search'
        '?pn=1&rn=%d&type=album&version=9.1.0.0&kweexVersion=1.0.2&wd=%s'
        % (rn, urllib.parse.quote(kw))
    )
    req = urllib.request.Request(
        url, headers={'User-Agent': UA, 'Accept': 'application/json'}
    )
    body = urllib.request.urlopen(req, timeout=8).read().decode('utf-8', 'ignore')
    data = json.loads(body)
    return (data.get('data') or {}).get('data') or []


WORDS = [
    '袍带', '神怪', '侠义', '短打', '公案', '传奇', '民间故事',
    '三侠五义', '七侠五义', '小八义', '隋唐演义', '杨家将', '岳飞传',
    '单口相声', '对口相声', '群口相声', '评书大全',
]

for kw in WORDS:
    names = [str(i.get('albumName'))[:22] for i in rows(kw, 5)]
    print('==', kw)
    for name in names:
        print('   ', name)
