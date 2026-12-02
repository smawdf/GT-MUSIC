"""用 mekui（飞鸟/小吟）源重建 assets/audio_db.json。

关键事实（已实测）：
- movielist 返回的 `id` 就是集号，从 1 连续到 count，因此按 id 数值排序即可，
  不需要解析「第N回」文本（薛家将/大唐侠女的标题格式混用 101集 与 0097，
  文本解析会把顺序打乱）。
- 每一回的 rid 写成 `<bookId>:<movieId>`，运行时由 lib/mekui.dart 换取直链。
- 时长 runtime 未知（movielist 不返回），先写 0，播放器加载后自行测得。
"""

import json
import os
import sys
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import palette_py  # noqa: E402
from mekui import movielist, search  # noqa: E402

UA = ('Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      'Chrome/131.0 Mobile Safari/537.36')
CACHE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '_cover_cache')

# key, 书名, 主讲, mekui bookId, 题材, 搜索关键词
BOOKS = [
    ('b1', '白眉大侠', '单田芳', '14989', '传统武侠', '白眉大侠'),
    ('b2', '乱世枭雄', '单田芳', '441', '家国传奇', '乱世枭雄'),
    ('b3', '三侠剑', '单田芳', '331', '侠义公案', '三侠剑'),
    ('b4', '三国演义', '单田芳', '338', '经典历史', '三国演义'),
    ('b5', '岳飞传', '刘兰芳', '70731', '家国传奇', '岳飞传'),
    ('b6', '隋唐演义', '单田芳', '383', '经典历史', '隋唐演义'),
    ('b7', '童林传', '单田芳', '447', '侠义公案', '童林传'),
    ('b8', '龙虎风云会', '单田芳', '15324', '传统武侠', '龙虎风云会'),
    ('b9', '薛家将', '单田芳', '288', '家国传奇', '薛家将'),
    ('b10', '铁伞怪侠', '单田芳', '299', '传统武侠', '铁伞怪侠'),
    ('b11', '燕王扫北', '单田芳', '275', '经典历史', '燕王扫北'),
    ('b12', '大唐侠女', '刘兰芳', '70758', '侠义公案', '大唐侠女'),
]


def cover_url(book_id, kw):
    for it in search(kw, 20):
        if str(it.get('id')) == book_id:
            return it.get('titlepic') or ''
    return ''


def download(url, dest):
    if not url:
        return False
    if os.path.exists(dest) and os.path.getsize(dest) > 1024:
        return True
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    try:
        with urllib.request.urlopen(req, timeout=25) as r:
            data = r.read()
        if len(data) < 1024:
            return False
        open(dest, 'wb').write(data)
        return True
    except Exception as e:
        print('   封面失败 %s' % e)
        return False


def main():
    os.makedirs(CACHE, exist_ok=True)
    db = {}
    metas = []
    grand = 0

    for key, title, artist, book_id, cat, kw in BOOKS:
        rows, count = movielist(book_id)
        if not rows:
            print('%s %s: 拿不到曲目，跳过' % (key, title))
            continue
        rows.sort(key=lambda r: int(r['id']))
        eps = []
        for i, r in enumerate(rows, 1):
            eps.append({
                'index': i,
                'rid': '%s:%s' % (book_id, r['id']),
                'name': (r.get('title') or '').strip(),
                'duration': 0,
            })
        cv = cover_url(book_id, kw)
        pal = None
        if cv:
            fn = os.path.join(CACHE, '%s%s' % (book_id, os.path.splitext(cv)[1] or '.jpg'))
            if download(cv, fn):
                pal = palette_py.pick_from_file(fn)
        db[key] = {
            'albumId': book_id,
            'title': title,
            'artist': artist,
            'total': len(eps),
            'resolvedAt': 1792598400,
            'cover': cv,
            'palette': pal,
            'episodes': eps,
        }
        grand += len(eps)
        metas.append((key, title, artist, cat, len(eps)))
        print('%-4s %-8s %-6s %4d 回  palette=%s' % (key, title, book_id, len(eps), 'ok' if pal else 'NULL'))

    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = os.path.join(root, 'assets', 'audio_db.json')
    with open(out, 'w', encoding='utf-8') as f:
        json.dump(db, f, ensure_ascii=False, indent=1, separators=(',', ': '))
    print('写出 %s：%d 本 %d 回' % (out, len(db), grand))

    print('\n--- state.dart metas ---')
    for key, title, artist, cat, n in metas:
        print("_Meta('%s', '%s', '%s', '%s', %d)" % (key, title, artist, cat, n))


if __name__ == '__main__':
    main()
