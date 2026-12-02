"""从酷我专辑详情页的 __NUXT__ 里抠出曲目表。

albumInfo 接口被 CSRF 挡死，但详情页本身是 SSR，曲目就在 HTML 里。
这里先把结构看清楚，再决定 Dart 侧怎么解析。
"""

import re
import urllib.request

UA = (
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
)
ALBUM = '45102569'


def main():
    req = urllib.request.Request(
        'https://www.kuwo.cn/album_detail/%s' % ALBUM,
        headers={'User-Agent': UA, 'Accept': 'text/html'},
    )
    with urllib.request.urlopen(req, timeout=20) as resp:
        body = resp.read().decode('utf-8', 'replace')

    for key in ('musiclist', 'musicList'):
        idx = body.find(key)
        print('== key', key, 'at', idx)
        if idx > 0:
            print(body[idx:idx + 600].replace('\n', ' ')[:600])

    # 曲目里最稳的锚点是 rid；顺便看书名有没有一起出现。
    for pat in (r'rid\\?"?\s*:\s*\\?"?(\d{4,})', r'"name":"([^"]{2,40})"'):
        found = re.findall(pat, body)[:8]
        print('pattern', pat, '->', found)


if __name__ == '__main__':
    main()
