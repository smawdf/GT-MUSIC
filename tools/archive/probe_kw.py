"""Probe which keywords the tingshu search actually returns results for."""
import json
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36'
)


def q(kw, rn=12):
    url = (
        'http://tingshu.kuwo.cn/tingshu/api/search/Search'
        '?pn=1&rn=%d&type=album&version=9.1.0.0&kweexVersion=1.0.2&wd=%s'
        % (rn, urllib.parse.quote(kw))
    )
    req = urllib.request.Request(
        url, headers={'User-Agent': UA, 'Accept': 'application/json'}
    )
    try:
        body = urllib.request.urlopen(req, timeout=8).read().decode('utf-8', 'ignore')
        data = json.loads(body)
    except Exception as exc:  # noqa: BLE001
        return 'ERR:%s' % exc
    rows = (data.get('data') or {}).get('data') or []
    return len(rows)


WORDS = [
    '评书', '相声', '武侠', '历史', '公案', '神话', '言情', '儿童',
    '三国', '水浒', '隋唐', '杨家将', '岳飞', '包公', '济公',
    '西游记', '聊斋', '白眉大侠', '田连元', '袁阔成', '连丽如', '王玥波',
]

for word in WORDS:
    print(word, q(word))
