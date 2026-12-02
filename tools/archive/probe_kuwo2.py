"""酷我专辑取歌表的接口探测（第二批）。

第一批结论：专辑搜索可用（search.kuwo.cn/r.s?ft=album），
但 `act=music&albumid=` 返回 nores，`www/api/www/album/albumInfo` 直接
"request is illegal"（缺 csrf 令牌）。这里补上「先取 kw_token 再带 csrf」
的常规走法，另试移动端 H5 接口。
"""

import http.cookiejar
import json
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
)
ALBUM = '74399040'


def build_opener():
    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
    return opener, jar


def fetch(opener, url, headers=None):
    hdrs = {'User-Agent': UA}
    if headers:
        hdrs.update(headers)
    req = urllib.request.Request(url, headers=hdrs)
    with opener.open(req, timeout=15) as resp:
        return resp.status, resp.read().decode('utf-8', 'replace')


def main():
    opener, jar = build_opener()
    st, _ = fetch(opener, 'https://www.kuwo.cn/')
    token = next((c.value for c in jar if c.name == 'kw_token'), '')
    print('home', st, 'kw_token', (token[:8] + '…') if token else '(none)')

    trials = [
        ('www albumInfo', 'https://www.kuwo.cn/api/www/album/albumInfo'
                          '?albumId=%s&pn=1&rn=30' % ALBUM,
         {'csrf': token, 'Referer': 'https://www.kuwo.cn/'}),
        ('www albumInfo(no csrf)', 'https://www.kuwo.cn/api/www/album/albumInfo'
                                   '?albumId=%s&pn=1&rn=30' % ALBUM,
         {'Referer': 'https://www.kuwo.cn/'}),
        ('h5 album info', 'https://m.kuwo.cn/newh5app/api/mobile/v1/album/info'
                          '?albumId=%s' % ALBUM, None),
        ('h5 album songs', 'https://m.kuwo.cn/newh5app/api/mobile/v1/album/song'
                           '?albumId=%s&page=1&limit=30' % ALBUM, None),
    ]
    for name, url, headers in trials:
        try:
            st, body = fetch(opener, url, headers)
            head = body[:180].replace('\n', ' ')
            extra = ''
            try:
                j = json.loads(body)
                data = j.get('data') if isinstance(j, dict) else None
                if isinstance(data, dict):
                    extra = ' keys=' + ','.join(list(data.keys())[:8])
                if isinstance(data, list):
                    extra = ' list=%d' % len(data)
            except Exception:
                pass
            print('->', name, st, len(body), extra, '|', head)
        except Exception as exc:  # noqa: BLE001
            print('->', name, 'ERR', str(exc)[:140])


if __name__ == '__main__':
    main()
