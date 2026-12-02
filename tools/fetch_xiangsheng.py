"""抓「相声」类专辑并落成 _book_<key>.json（apply_book.py 的输入格式）。

和 batch_mekui 的区别：这里逐集做字节探测，把切片的试听残片（<1.5MB）剔掉，
因为相声合辑里常混着平台放的十几 KB 提示音。
"""

import concurrent.futures as cf
import json
import sys
import time

sys.path.insert(0, 'tools')
from mekui import audio_size, movielist, series_url  # noqa: E402

MIN_BYTES = 1_500_000

# (键, bookId, 标题, 主讲, 封面)
ALBUMS = [
    ('b13', '73944', '郭德纲2005相声合辑', '郭德纲、于谦',
     'https://img2.kuwo.cn/star/albumcover/500/21/90/2045405091.jpg'),
    ('b14', '73902', '郭德纲于谦超清相声伴眠专享', '郭德纲、于谦',
     'https://img2.kuwo.cn/star/albumcover/500/77/53/1699368368.jpg'),
    ('b15', '73943', '郭德纲单口相声全集', '郭德纲',
     'https://img2.kuwo.cn/star/albumcover/500/77/53/1699368368.jpg'),
]


def probe(book_id, row, index):
    url, title = series_url(book_id, row['id'])
    name = (title or row.get('title') or '').strip()
    if not url:
        return {'index': index, 'rid': '%s:%s' % (book_id, row['id']), 'name': name,
                'duration': 0, '_skip': 'no-sign'}
    size, ctype = audio_size(url)
    if size < MIN_BYTES:
        return {'index': index, 'rid': '%s:%s' % (book_id, row['id']), 'name': name,
                'duration': 0, '_skip': '%d bytes %s' % (size, ctype)}
    return {'index': index, 'rid': '%s:%s' % (book_id, row['id']), 'name': name,
            'duration': 0, '_bytes': size}


def main():
    only = sys.argv[1:] or None
    for key, book_id, title, artist, cover in ALBUMS:
        if only and key not in only:
            continue
        t0 = time.time()
        rows, total = movielist(book_id)
        print('%s %s: count=%s rows=%d' % (key, title, total, len(rows)))
        with cf.ThreadPoolExecutor(max_workers=8) as ex:
            got = list(ex.map(lambda p: probe(book_id, p[1], p[0] + 1), enumerate(rows)))
        good = [e for e in got if '_skip' not in e]
        bad = [e for e in got if '_skip' in e]
        for e in bad:
            print('   跳过 %s（%s）' % (e['name'], e['_skip']))
        for e in good:
            e.pop('_bytes', None)
        doc = {'albumId': book_id, 'title': title, 'artist': artist, 'company': '',
               'cover': cover, 'total': len(good), 'episodes': good}
        with open('tools/data/_book_%s.json' % key, 'w', encoding='utf-8', newline='\n') as f:
            json.dump(doc, f, ensure_ascii=False, indent=1)
        print('  -> tools/data/_book_%s.json  可播 %d / 原始 %d  %.1fs'
              % (key, len(good), len(rows), time.time() - t0))


if __name__ == '__main__':
    main()
