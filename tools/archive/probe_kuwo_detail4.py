"""看酷我专辑详情页里，曲目标题到底以什么形式出现。

目的：__NUXT__ 里 name 是变量别名，取不到字面量；如果 SSR 的 DOM 里有可读
标题（和 rid 一一对应），就能把「第 N 集」换成真回目名。
"""

import re
import urllib.request

UA = (
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
)
ALBUM = '74399040'  # 隋唐演义，142 集


def main():
    req = urllib.request.Request(
        'https://www.kuwo.cn/album_detail/%s' % ALBUM,
        headers={'User-Agent': UA, 'Accept': 'text/html'},
    )
    with urllib.request.urlopen(req, timeout=20) as resp:
        body = resp.read().decode('utf-8', 'replace')

    rids = re.findall(r'musicrid\s*:\s*"MUSIC_(\d+)"', body)
    print('rids in page:', len(rids), rids[:3])

    # 找 rid 与标题可能相邻的位置：rid 出现在 DOM 属性里的情形
    for m in list(re.finditer(r'MUSIC_(\d+)', body))[:2]:
        start = max(0, m.start() - 200)
        print('--- context around', m.group(1))
        print(re.sub(r'\s+', ' ', body[start:m.start() + 200])[:400])

    zh = re.findall(r'>([\u4e00-\u9fff][^<>]{3,40})<', body)
    print('chinese text nodes:', len(zh), zh[:8])


if __name__ == '__main__':
    main()
