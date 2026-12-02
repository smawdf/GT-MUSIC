"""扩库采集器：关键词 -> albumId -> 专辑元数据 -> 曲目 -> 抽样可播性。

只读探测，结果写 tools/data/_expand_candidates.json，不改 assets/audio_db.json。
真正入库走 apply_book.py 那一套。
"""

import ast
import json
import re
import sys
import time
import urllib.parse
import urllib.request

UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0'
MIN_FULL = 400_000

# 评书/曲艺关键词：演员名 + 传统书目 + 门类
KEYWORDS = [
    '单田芳', '袁阔成', '刘兰芳', '田连元', '连丽如', '王玥波', '郭德纲', '于谦',
    '评书', '白眉大侠', '隋唐演义', '三国演义', '水浒传', '岳飞传', '杨家将',
    '七侠五义', '童林传', '乱世枭雄', '大明英烈', '三侠剑', '龙虎风云会',
    '连环套', '封神演义', '东周列国', '大隋唐', '薛家将', '呼家将',
    '相声', '单口相声', '传统相声', '有声小说', '广播剧',
]

SEARCH = (
    'http://search.kuwo.cn/r.s?all=%s&ft=music&itemset=web_2013&client=kt'
    '&pn=%d&rn=%d&rformat=json&encoding=utf8'
)
ALBUMINFO = (
    'http://search.kuwo.cn/r.s?stype=albuminfo&albumid=%s'
    '&vipver=1&encoding=utf8&rformat=json'
)
ALBUM_SONGS = (
    'http://search.kuwo.cn/r.s?stype=album&albumid=%s&rn=10&pn=%d'
    '&rformat=json&encoding=utf8&vipver=1'
)


def get(url, timeout=15):
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def loose_dict(raw):
    """服务端返回 Python 字面量（单引号）；尝试整体解析，失败则提取首个 key 值。"""
    try:
        return ast.literal_eval(raw)
    except Exception:
        return None


def field(raw, key):
    m = re.search(r"'%s'\s*:\s*'([^']*)'" % re.escape(key), raw)
    return m.group(1) if m else ''


def search_album_ids(pages=2):
    ids = {}
    for kw in KEYWORDS:
        q = urllib.parse.quote(kw)
        for pn in range(pages):
            try:
                raw = get(SEARCH % (q, pn, 30)).decode('utf-8', 'replace')
                d = loose_dict(raw)
            except Exception:
                continue
            if not d:
                continue
            for s in d.get('abslist') or []:
                aid = str(s.get('ALBUMID') or '0')
                if aid != '0':
                    ids.setdefault(aid, set()).add(kw)
        time.sleep(0.1)
    return ids


def album_meta(aid):
    try:
        raw = get(ALBUMINFO % aid).decode('utf-8', 'replace')
    except Exception:
        return None
    name = field(raw, 'album')
    if not name:
        return None
    return {
        'albumId': aid,
        'album': name,
        'artist': field(raw, 'artist') or field(raw, 'fartist'),
        'company': field(raw, 'company'),
        'cover': field(raw, 'hts_img'),
    }


def count_tracks(aid, cap=12):
    """翻页数曲目；对 400 回的大书只探前 cap 页并读 TOTAL。"""
    seen = set()
    total = 0
    for pn in range(cap):
        try:
            raw = get(ALBUM_SONGS % (aid, pn)).decode('utf-8', 'replace')
            d = loose_dict(raw)
        except Exception:
            break
        if not d:
            break
        page = d.get('abslist') or []
        total = int(float(d.get('TOTAL') or total or 0))
        if not page:
            break
        for row in page:
            rid = re.sub(r'\D', '', str(row.get('MUSICRID') or ''))
            if rid:
                seen.add(rid)
        if total and len(seen) >= total:
            break
    return len(seen), total


def main():
    print('== 1. 关键词聚合 ==')
    ids = search_album_ids(pages=2)
    print('唯一 albumId: %d' % len(ids))

    print('== 2. 专辑元数据 ==')
    metas = []
    for aid in ids:
        m = album_meta(aid)
        if m:
            metas.append(m)
        time.sleep(0.05)
    print('取到元数据: %d' % len(metas))

    print('== 3. 曲目规模 ==')
    for m in metas:
        n, total = count_tracks(m['albumId'])
        m['tracks'] = max(n, total)
        time.sleep(0.05)

    metas.sort(key=lambda x: -x['tracks'])
    long_books = [m for m in metas if m['tracks'] >= 20]
    print('>=20 回的专辑: %d' % len(long_books))

    out = 'tools/data/_expand_candidates.json'
    with open(out, 'w', encoding='utf-8') as f:
        json.dump(metas, f, ensure_ascii=False, indent=1)
    print('已写 %s' % out)

    print('\n%-10s %-6s %-34s %s' % ('albumId', '回数', '专辑', '主讲'))
    for m in long_books[:45]:
        print(
            '%-10s %-6d %-34s %s'
            % (m['albumId'], m['tracks'], m['album'][:32], m['artist'][:18])
        )


if __name__ == '__main__':
    sys.exit(main())
