"""Check page boundaries: does page N continue where page N-1 stopped?"""
import json
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36'
)
BASE = 'http://mobi.kuwo.cn'
VER = '9.1.0.0'


def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    return urllib.request.urlopen(req, timeout=12).read().decode('utf-8', 'ignore')


def albuminfo(album_id, page, rn=200):
    url = (
        '%s/r.s?stype=albuminfo&loginUid=0&loginSid=null'
        '&prod=kwplayer_ar_%s&bkprod=kwbook_ar_%s'
        '&source=kwplayer_ar_%s_t18.apk&bksource=kwbook_ar_%s_t18.apk'
        '&corp=kuwo&albumid=%s&pn=%d&rn=%d'
        '&show_copyright_off=1&vipver=MUSIC_%s_BCS17&mobi=1&sortby=3&iskwbook=1'
        % (BASE, VER, VER, VER, VER, album_id, page, rn, VER)
    )
    return json.loads(get(url))


def search(kw, rn=3):
    url = (
        'http://tingshu.kuwo.cn/tingshu/api/search/Search'
        '?pn=1&rn=%d&type=album&version=%s&kweexVersion=1.0.2&wd=%s'
        % (rn, VER, urllib.parse.quote(kw))
    )
    data = json.loads(get(url))
    return (data.get('data') or {}).get('data') or []


for kw in ['白眉大侠 单田芳', '三国演义 单田芳', '乱世枭雄 单田芳']:
    hits = search(kw)
    if not hits:
        continue
    album = str(hits[0].get('albumId'))
    print('ALBUM', album, 'songnum', albuminfo(album, 0).get('songnum'))
    for page in (0, 1):
        rows = albuminfo(album, page).get('musiclist') or []
        if not rows:
            print('  page', page, 'EMPTY')
            continue
        print('  page', page, 'n=%d' % len(rows),
              'first=', rows[0].get('name'), '| last=', rows[-1].get('name'))
