"""Inspect what the tingshu search actually returns for a few keywords."""
import json
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36'
)


def rows(kw, rn=10):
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


for kw in ['武侠', '历史', '公案', '儿童', '评书', '相声']:
    print('==', kw)
    for item in rows(kw, 10)[:6]:
        print('  ', item.get('albumName'), '|', item.get('artistName'),
              '|', item.get('musicNum'))
