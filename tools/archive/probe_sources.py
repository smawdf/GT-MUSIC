"""候选书源探测：判断哪些站能「搜到 + 拿到可播直链」。

判据三条，缺一条就不算源：
  1) 有检索入口（关键词能返回书目）
  2) 能拿到整本集表
  3) 每集有可直接播放的音频地址（非 m3u8 分片、非加密）

只发 GET，不登录、不带 cookie —— 先看「最裸」的情况下能不能通。
"""

import re
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
)
KW = urllib.parse.quote('单田芳')

CANDIDATES = [
    ('喜马拉雅·搜索API', 'https://www.ximalaya.com/revision/search/main'
                         '?core=album&kw=%s&page=1&rows=3' % KW),
    ('蜻蜓FM·webAPI', 'https://webapi.qingting.fm/api/v1/search?keyword=%s' % KW),
    ('懒人听书·搜索', 'https://www.lrts.me/search/all?keyword=%s' % KW),
    ('我听评书网·首页', 'https://www.5ips.net/'),
    ('评书吧·首页', 'http://www.pingshu8.com/'),
    ('评书网·ysts8', 'http://www.ysts8.com/'),
    ('云听·首页', 'https://www.radio.cn/'),
]


def fetch(url):
    req = urllib.request.Request(
        url,
        headers={
            'User-Agent': UA,
            'Accept': 'text/html,application/json;q=0.9,*/*;q=0.8',
            'Accept-Language': 'zh-CN,zh;q=0.9',
        },
    )
    with urllib.request.urlopen(req, timeout=12) as resp:
        return resp.status, resp.headers.get('Content-Type', ''), resp.read()


def main():
    for name, url in CANDIDATES:
        try:
            st, ctype, raw = fetch(url)
        except Exception as exc:  # noqa: BLE001
            print('--', name, 'ERR', str(exc)[:80])
            continue
        body = raw.decode('utf-8', 'replace')
        mp3 = re.findall(r'https?://[^\s"\'<>]+\.mp3[^\s"\'<>]*', body)[:2]
        print('--', name, st, ctype.split(';')[0], len(body),
              'mp3=%d' % len(mp3), 'm3u8=%s' % ('m3u8' in body))
        if mp3:
            print('    mp3:', mp3[0][:110])
        if 'json' in ctype:
            print('    json:', body[:200].replace('\n', ' '))


if __name__ == '__main__':
    main()
