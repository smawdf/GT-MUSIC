"""修两本书：b6 隋唐演义（主讲错配 + 源不完整）、b7 童林传（CDN 404）。

实测结论：
- mekui bookId 383「隋唐演义」的 player 是**田连元**，不是单田芳；且该专辑
  部分回目只返回 ~20KB 的截断 mp3（1/50/229/230 回全废，115/180 回正常）。
  → 换成 302「新隋唐演义」（单田芳，150 回，三抽 21.9–23.2MB 全完整）。
- mekui bookId 447「童林传」的音源是 `http://wting.info:81/asdb/...` 直链，
  整本 404。→ 换成 280「童林传」（单田芳，300 回，17.2–23.0MB 全完整）。
"""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import palette_py  # noqa: E402
from mekui import movielist, search  # noqa: E402
import urllib.parse  # noqa: E402
import urllib.request  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, 'tools', 'data', '_cover_cache')
UA = {'User-Agent': 'Mozilla/5.0', 'Referer': 'http://www.kuwo.cn/'}

# key, 新 bookId, 搜索关键词, 期望 player, 书名
TARGETS = [
    ('b6', '302', '新隋唐演义', '单田芳', '隋唐演义'),
    ('b7', '280', '童林传', '单田芳', '童林传'),
]


def pick_pic(kw, book_id):
    for it in search(kw, 20):
        if str(it.get('id')) == book_id:
            p = it.get('titlepic') or ''
            if p and 'shuyinfm' not in p:
                return p
    # mekui 封面多为失效的 OSS 图，回落酷我歌曲搜索同名封面
    u = ('http://search.kuwo.cn/r.s?all=%s&ft=music&itemset=web_2013&client=kt'
         '&pn=0&rn=8&rformat=json&encoding=utf8'
         % urllib.parse.quote(kw))
    d = json.loads(urllib.request.urlopen(
        urllib.request.Request(u, headers=UA), timeout=20
    ).read().decode('utf-8', 'replace').replace("'", '"'))
    for it in d.get('abslist') or []:
        s = it.get('web_albumpic_short') or ''
        if s:
            return 'http://img1.kuwo.cn/star/albumcover/500/' + s.split('/', 1)[1]
    return ''


def main():
    db = json.load(open(os.path.join(ROOT, 'assets', 'audio_db.json'), encoding='utf-8'))
    for key, book_id, kw, player, title in TARGETS:
        rows, count = movielist(book_id)
        rows.sort(key=lambda r: int(r['id']))
        eps = [{
            'index': i,
            'rid': '%s:%s' % (book_id, r['id']),
            'name': (r.get('title') or '').strip(),
            'duration': 0,
        } for i, r in enumerate(rows, 1)]
        cover = pick_pic(kw, book_id)
        pal = None
        if cover:
            fn = os.path.join(CACHE, key + '_fix.jpg')
            try:
                data = urllib.request.urlopen(
                    urllib.request.Request(cover, headers={'User-Agent': 'Mozilla/5.0'}),
                    timeout=25).read()
                if len(data) > 1024:
                    open(fn, 'wb').write(data)
                    pal = palette_py.pick_from_file(fn)
            except Exception as e:
                print('   封面失败', e)
        db[key].update({
            'albumId': book_id,
            'total': len(eps),
            'cover': cover,
            'palette': pal,
            'episodes': eps,
        })
        print('%-4s %-8s -> id=%s %d 回 palette=%s' % (key, title, book_id, len(eps), 'ok' if pal else 'NULL'))

    with open(os.path.join(ROOT, 'assets', 'audio_db.json'), 'w', encoding='utf-8') as f:
        json.dump(db, f, ensure_ascii=False, indent=1, separators=(',', ': '))
    print('已写 audio_db.json')


if __name__ == '__main__':
    main()
