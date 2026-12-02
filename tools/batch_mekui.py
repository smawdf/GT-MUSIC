"""批量抓取 mekui 书单（音量按需，可重复执行覆盖）。"""

import concurrent.futures as cf
import json
import sys
import time

sys.path.insert(0, 'tools')
from mekui import movielist, series_url, episode_no  # noqa: E402

# (键, 书名, 主讲, 分类, bookId) —— bookId 已人工核对首集标题
BOOKS = [
    ('b1', '白眉大侠', '单田芳', '武侠', '14989'),
    ('b2', '乱世枭雄', '单田芳', '历史', '441'),
    ('b3', '三侠剑', '单田芳', '武侠', '331'),
    ('b5', '岳飞传', '刘兰芳', '历史', '70731'),
    ('b6', '隋唐演义', '单田芳', '历史', '383'),
    ('b7', '童林传', '单田芳', '武侠', '447'),
    ('b8', '龙虎风云会', '单田芳', '武侠', '15324'),
    ('b9', '薛家将', '单田芳', '历史', '288'),
    ('b10', '铁伞怪侠', '单田芳', '武侠', '299'),
    ('b11', '燕王扫北', '单田芳', '历史', '275'),
    ('b12', '大唐侠女', '刘兰芳', '武侠', '70758'),
]


def scrape(book_id):
    rows, total = movielist(book_id)
    print('  %s: %d 集' % (book_id, len(rows)))
    out = []

    def work(row):
        url, title = series_url(book_id, row['id'])
        return {'movieId': str(row['id']), 'title': title or row.get('title', ''),
                'url': url, 'no': episode_no(title or row.get('title', ''))}

    with cf.ThreadPoolExecutor(max_workers=8) as ex:
        out = list(ex.map(work, rows))
    out.sort(key=lambda e: e['no'])
    ok = [e for e in out if e['url']]
    return {'bookId': book_id, 'total': total, 'episodes': ok,
            'failed': len(out) - len(ok)}


def main():
    result = {}
    for key, title, artist, cat, bid in BOOKS:
        t0 = time.time()
        try:
            data = scrape(bid)
        except Exception as e:
            print('%s %s FAIL %s' % (key, title, e))
            continue
        data.update({'key': key, 'title': title, 'artist': artist, 'category': cat})
        result[key] = data
        print('%s %-8s %-4s 回数=%-4d 失败=%d  %.1fs'
              % (key, title, bid, len(data['episodes']), data['failed'],
                 time.time() - t0))

    json.dump(result, open('tools/data/_mekui_all.json', 'w', encoding='utf-8'),
              ensure_ascii=False, indent=1)
    print('\n已写 tools/data/_mekui_all.json  合计 %d 回'
          % sum(len(v['episodes']) for v in result.values()))


if __name__ == '__main__':
    sys.exit(main())
