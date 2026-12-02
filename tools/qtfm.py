"""蜻蜓 FM（qingtingfm）抓取器 —— 官方 webapi 全匿名，无签名无登录。

接口（2026-10 实测，PC 直连可通）：
  搜索    GET https://webapi.qtfm.cn/api/mobile/search/keyword/{kw}
          -> {channels:{total,data:[{id,title,cover,program_count,playcount,podcasters}]},
              programs:{...}, all:{...}}
  专辑    GET /api/mobile/channels/{cid}                -> {channel:{...}}
  集表    GET /api/mobile/player/channels/{cid}/pages/{n}
          -> {pageIndex, pageSize:30, total, programs:[{programId,title,duration}]}
  播放    GET /api/mobile/channels/{cid}/programs/{pid}
          -> {programInfo:{audioUrl,...}}，audioUrl 302 到 vohwod-sign.qtfm.cn/*.m4a

注意：programs/{pid} 里那个 pid 是「锚定集」，返回包含它的那一页；
真正的分页要打 pages/{n}。用 programs/0 永远只给第 1 页（实测）。
"""

import concurrent.futures as cf
import json
import re
import sys
import urllib.parse
import urllib.request

UA = ('Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      'Chrome/131.0 Mobile Safari/537.36')
BASE = 'https://webapi.qtfm.cn'
PAGE_SIZE = 30


def get(url, timeout=20):
    req = urllib.request.Request(url, headers={
        'User-Agent': UA, 'Referer': 'https://m.qtfm.cn/', 'Accept': 'application/json,*/*'})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read().decode('utf-8', 'replace')


def getj(url, timeout=20):
    return json.loads(get(url, timeout))


def search(kw, size=None):
    """返回 (albums, programs)。albums 是要接进听书 App 的东西，programs 多是播客单集。"""
    d = getj('%s/api/mobile/search/keyword/%s' % (BASE, urllib.parse.quote(kw)))
    albums = ((d.get('channels') or {}).get('data') or [])
    eps = ((d.get('programs') or {}).get('data') or [])
    if size:
        albums, eps = albums[:size], eps[:size]
    return albums, eps


def album(cid):
    return (getj('%s/api/mobile/channels/%s' % (BASE, cid)).get('channel') or {})


def episodes(cid, limit=100000):
    """整本章节表。total 从第一页读，30 条一页。"""
    out, total, page = [], 0, 1
    while True:
        d = getj('%s/api/mobile/player/channels/%s/pages/%d' % (BASE, cid, page))
        total = d.get('total') or total
        rows = d.get('programs') or []
        if not rows:
            break
        out.extend(rows)
        if len(out) >= total or len(out) >= limit or page > 200:
            break
        page += 1
    return out, total


def audio_url(cid, pid):
    pi = (getj('%s/api/mobile/channels/%s/programs/%s' % (BASE, cid, pid))
          .get('programInfo') or {})
    return pi.get('audioUrl'), pi.get('title'), pi.get('duration')


def audio_probe(url):
    """跟随 302，只读头部，返回 (字节数, 类型, 落地域名)。"""
    try:
        req = urllib.request.Request(url, headers={'User-Agent': UA})
        with urllib.request.urlopen(req, timeout=25) as r:
            n = r.headers.get('Content-Length')
            return (int(n) if n and n.isdigit() else 0,
                    r.headers.get('Content-Type') or '',
                    urllib.parse.urlparse(r.url).netloc)
    except Exception as e:
        return 0, str(e)[:40], ''


def episode_no(title):
    m = re.match(r'\s*(\d{1,4})', title or '')
    return int(m.group(1)) if m else 0


def main():
    kw = sys.argv[1] if len(sys.argv) > 1 else '白眉大侠'
    albums, _ = search(kw, size=5)
    print('搜索 %r：专辑 %d 条' % (kw, len(albums)))
    for a in albums:
        print('  cid=%-8s 集数=%-4s 播放=%-9s %s'
              % (a.get('id'), a.get('program_count'), a.get('playcount'),
                 str(a.get('title'))[:44]))
    if not albums:
        return
    cid = albums[0]['id']
    a = album(cid)
    print('\n专辑 %s 《%s》 集数=%s 完结=%s'
          % (cid, a.get('title'), a.get('program_count'), a.get('finished')))
    eps, total = episodes(cid)
    print('抓章节 %d 条 (total=%s)' % (len(eps), total))
    for e in eps[:3]:
        print('   %s 第%d回 %s' % (e.get('programId'), episode_no(e.get('title')),
                                   str(e.get('title'))[:40]))

    first, last = eps[0], eps[-1]
    print('\n播放地址抽样：')
    with cf.ThreadPoolExecutor(max_workers=2) as ex:
        futs = {ex.submit(audio_url, cid, e['programId']): e for e in (first, last)}
        for f in cf.as_completed(futs):
            url, title, dur = f.result()
            if not url:
                print('  %s 无地址' % str(title)[:30])
                continue
            size, ctype, host = audio_probe(url)
            print('  %s' % str(title)[:38])
            print('    时长 %ss  大小 %.2fMB  类型 %s  落地 %s'
                  % (dur, size / 1048576.0, ctype, host))

    out = 'tools/data/_qtfm_%s.json' % cid
    json.dump({'cid': cid, 'title': a.get('title'), 'cover': a.get('cover'),
               'count': total, 'episodes': eps}, open(out, 'w', encoding='utf-8'),
              ensure_ascii=False)
    print('\n已写 %s' % out)


if __name__ == '__main__':
    main()
