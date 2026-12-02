"""酷我专辑详情页探测：看 SSR 页面里有没有内嵌完整曲目表。

前情：`ft=music` 按「书名+演播者」搜歌，小专辑（1~13 集）根本搜不出来，
`albumInfo` 被 CSRF 挡死。所以试第三条路 —— 专辑详情页是 Nuxt SSR，
曲目大概率就在 `window.__NUXT__` 里。
"""

import re
import urllib.request

UA = (
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
)
ALBUMS = {
    '隋唐演义(142)': '74399040',
    '郭德纲相声3(1)': '45102569',
    '三国演义 张悦楷(156)': '5000274',
}


def fetch(url):
    req = urllib.request.Request(url, headers={
        'User-Agent': UA,
        'Accept': 'text/html,application/xhtml+xml',
    })
    with urllib.request.urlopen(req, timeout=20) as resp:
        return resp.status, dict(resp.headers), resp.read().decode('utf-8', 'replace')


def main():
    for name, aid in ALBUMS.items():
        for url in ('https://www.kuwo.cn/album_detail/%s' % aid,
                    'https://m.kuwo.cn/newh5app/album_detail/%s' % aid):
            try:
                st, headers, body = fetch(url)
            except Exception as exc:  # noqa: BLE001
                print(name, url, 'ERR', str(exc)[:80])
                continue
            setc = [v for k, v in headers.items() if k.lower() == 'set-cookie']
            has_nuxt = '__NUXT__' in body
            rids = re.findall(r'"rid"\s*:\s*"?(\d{4,})', body)[:3]
            names = re.findall(r'"name"\s*:\s*"([^"]{2,40})"', body)[:3]
            print('--', name, url.split('/')[2], st, len(body),
                  'nuxt=%s' % has_nuxt, 'set-cookie=%d' % len(setc), 'rids', rids)
            if names:
                print('    names sample', names)


if __name__ == '__main__':
    main()
