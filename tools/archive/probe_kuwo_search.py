"""探针：验证「关键词 -> 歌曲 -> ALBUMID -> 专辑曲目」这条扩库链路能挖出多少真实专辑。

只读，不改任何数据。输出唯一 albumId 数量与候选清单。
"""

import ast
import json
import sys
import urllib.parse
import urllib.request

UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0'

KEYWORDS = [
    '单田芳', '袁阔成', '刘兰芳', '田连元', '连丽如', '王玥波', '郭德纲',
    '评书', '白眉大侠', '隋唐演义', '三国演义', '水浒传', '岳飞传', '杨家将',
    '七侠五义', '童林传', '乱世枭雄', '大明英烈', '相声', '有声小说',
]


def search(kw, pn=0, rn=30):
    q = urllib.parse.quote(kw)
    url = (
        'http://search.kuwo.cn/r.s?all=%s&ft=music&itemset=web_2013&client=kt'
        '&pn=%d&rn=%d&rformat=json&encoding=utf8' % (q, pn, rn)
    )
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    with urllib.request.urlopen(req, timeout=15) as r:
        raw = r.read().decode('utf-8', 'replace')
    # 服务端用单引号包 key，不是合法 JSON，按 Python 字面量解析
    return ast.literal_eval(raw)


def main():
    albums = {}
    for kw in KEYWORDS:
        try:
            d = search(kw)
        except Exception as e:
            print('  !! %s -> %s' % (kw, e))
            continue
        songs = d.get('abslist') or []
        hits = d.get('HIT') or d.get('TOTAL')
        added = 0
        for s in songs:
            aid = str(s.get('ALBUMID') or '0')
            if aid == '0':
                continue
            if aid not in albums:
                albums[aid] = {
                    'album': s.get('ALBUM') or '',
                    'artist': s.get('ARTIST') or '',
                    'artistid': s.get('ARTISTID') or '',
                }
                added += 1
        print('[%s] hit=%s songs=%d new_albums=%d' % (kw, hits, len(songs), added))

    print('\n=== 唯一专辑 %d 个 ===' % len(albums))
    rows = sorted(albums.items(), key=lambda kv: kv[1]['album'])
    for aid, a in rows[:60]:
        print('%s\t%s\t%s' % (aid, a['album'][:40], a['artist'][:20]))


if __name__ == '__main__':
    sys.exit(main())
