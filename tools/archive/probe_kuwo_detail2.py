"""酷我专辑：详情页取 kw_token 后再调 albumInfo（第三轮探测）。

发现：`www.kuwo.cn/album_detail/<id>` 返回 200 + 一个 Set-Cookie（很可能就是
kw_token）。若拿到它，`/api/www/album/albumInfo` 的 CSRF 校验就该过了。
同时把 __NUXT__ 里跟曲目相关的键名打出来，作为备选方案。
"""

import http.cookiejar
import json
import re
import urllib.request

UA = (
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
)
ALBUM = '45102569'  # 郭德纲相声 3，只有 1 集，最容易被搜索漏掉


def main():
    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))

    req = urllib.request.Request(
        'https://www.kuwo.cn/album_detail/%s' % ALBUM,
        headers={'User-Agent': UA, 'Accept': 'text/html'},
    )
    with opener.open(req, timeout=20) as resp:
        body = resp.read().decode('utf-8', 'replace')
    print('cookies:', [(c.name, c.value[:12] + '…') for c in jar])
    token = next((c.value for c in jar if c.name == 'kw_token'), '')

    keys = sorted(set(re.findall(r'\b(musiclist|songs|trackList|musicList|album)\b', body)))
    print('nuxt keys found:', keys)

    for label, url in [
        ('albumInfo csrf', 'https://www.kuwo.cn/api/www/album/albumInfo'
                           '?albumId=%s&pn=1&rn=100' % ALBUM),
    ]:
        hdrs = {'User-Agent': UA, 'Referer': 'https://www.kuwo.cn/',
                'csrf': token, 'Accept': 'application/json'}
        try:
            r = urllib.request.Request(url, headers=hdrs)
            with opener.open(r, timeout=20) as resp:
                text = resp.read().decode('utf-8', 'replace')
            print('->', label, resp.status, len(text), text[:220].replace('\n', ' '))
            try:
                j = json.loads(text)
                data = j.get('data') or {}
                songs = data.get('musicList') or []
                print('   musicList:', len(songs),
                      [s.get('name') for s in songs[:3]])
            except Exception as exc:  # noqa: BLE001
                print('   parse fail', exc)
        except Exception as exc:  # noqa: BLE001
            print('->', label, 'ERR', str(exc)[:120])


if __name__ == '__main__':
    main()
