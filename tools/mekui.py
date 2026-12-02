"""飞鸟「小吟/RuanYin」源（mekui.com）抓取器。

签名算法（从 dump/plugin/src/sources/cn/ms/wai/ting/XiaoYinService.java 还原）：
  参数按 key 字母序拼成 act=wapseries&id=<book>&mod=movie&movieId=<mv>&t=<ts>
  再接固定密钥段，整串取 md5 作为 token。
  SeriesUrl 会 302 到 mp3.aikeu.com 的完整音频（25MB 级），无需登录。
"""

import concurrent.futures as cf
import hashlib
import json
import re
import sys
import time
import urllib.parse
import urllib.request

UA = ('Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      'Chrome/131.0 Mobile Safari/537.36')
BASE = 'https://m.mekui.com'
SECRET = 'token=056a308c515e16b2fe5a5c631319339cbc60a8ee0e03d016'


def get(url, timeout=20):
    req = urllib.request.Request(url, headers={
        'User-Agent': UA, 'Referer': BASE + '/', 'Accept': 'application/json,*/*'})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read().decode('utf-8', 'replace')


def search(kw, size=5):
    d = json.loads(get('%s/api/search/ecms?page=1&pageSize=%d&keyword=%s'
                       % (BASE, size, urllib.parse.quote(kw))))
    return (d.get('data') or {}).get('list') or []


def movielist(book, pagesize=100):
    """整本章节表；响应里 count 是总集数。"""
    out = []
    page = 1
    total = None
    while True:
        d = json.loads(get('%s/ecmsapi/index.php?mod=movie&act=movielist'
                           '&id=%s&page=%d&pagesize=%d' % (BASE, book, page, pagesize)))
        data = d.get('data') or {}
        total = data.get('count') or total
        rows = data.get('moielist') or []
        if not rows:
            break
        out.extend(rows)
        if total and len(out) >= int(total):
            break
        page += 1
        if page > 80:
            break
    return out, total


def series_url(book, movie):
    t = int(time.time())
    raw = 'act=wapseries&id=%s&mod=movie&movieId=%s&t=%d&%s' % (book, movie, t, SECRET)
    token = hashlib.md5(raw.encode()).hexdigest()
    d = json.loads(get('%s/ecmsapi/index.php?act=wapseries&mod=movie&id=%s'
                       '&movieId=%s&t=%d&token=%s' % (BASE, book, movie, t, token)))
    if str(d.get('code')) != '1':
        return None, d.get('message')
    data = d.get('data') or {}
    return data.get('SeriesUrl'), data.get('SeriesTitle')


def audio_size(url):
    try:
        req = urllib.request.Request(url, headers={'User-Agent': UA, 'Referer': BASE + '/'})
        with urllib.request.urlopen(req, timeout=25) as r:
            n = r.headers.get('Content-Length')
            ctype = r.headers.get('Content-Type') or ''
            if n and n.isdigit():
                return int(n), ctype
            got = 0
            while got < 8 << 20:
                b = r.read(1 << 16)
                if not b:
                    break
                got += len(b)
            return got, ctype
    except Exception as e:
        return 0, str(e)[:40]


def episode_no(title):
    m = re.search(r'(\d{1,4})\s*$', title or '')
    if m:
        return int(m.group(1))
    m = re.search(r'第\s*(\d{1,4})\s*[回集]', title or '')
    return int(m.group(1)) if m else 0


def main():
    book = sys.argv[1]
    name = sys.argv[2] if len(sys.argv) > 2 else book
    rows, total = movielist(book)
    print('%s: 抓到章节 %d 条 (count=%s)' % (name, len(rows), total))

    def work(row):
        url, title = series_url(book, row['id'])
        return {'movieId': row['id'], 'title': title or row.get('title'),
                'url': url, 'no': episode_no(title or row.get('title'))}

    eps = []
    with cf.ThreadPoolExecutor(max_workers=8) as ex:
        for i, e in enumerate(ex.map(work, rows), 1):
            eps.append(e)
            if i % 50 == 0:
                print('  签名 %d/%d' % (i, len(rows)))

    eps.sort(key=lambda e: e['no'])
    miss = [e for e in eps if not e['url']]
    print('签名成功 %d，失败 %d' % (len(eps) - len(miss), len(miss)))

    json.dump({'bookId': book, 'name': name, 'episodes': eps},
              open('tools/data/_mekui_%s.json' % book, 'w', encoding='utf-8'),
              ensure_ascii=False, indent=1)
    print('已写 tools/data/_mekui_%s.json' % book)

    picks = [eps[0], eps[len(eps) // 2], eps[-1]] if eps else []
    for e in picks:
        if e['url']:
            sz, ct = audio_size(e['url'])
            print('  样本 第%s回 %s -> %.1fMB %s'
                  % (e['no'], e['title'], sz / 1048576, ct))


if __name__ == '__main__':
    sys.exit(main())
