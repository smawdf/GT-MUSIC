"""Check whether tingshu albuminfo returns tracks in ascending episode order."""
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
    return urllib.request.urlopen(req, timeout=10).read().decode('utf-8', 'ignore')


def search(kw):
    url = (
        'http://tingshu.kuwo.cn/tingshu/api/search/Search'
        '?pn=1&rn=5&type=album&version=%s&kweexVersion=1.0.2&wd=%s'
        % (VER, urllib.parse.quote(kw))
    )
    data = json.loads(get(url))
    return (data.get('data') or {}).get('data') or []


def albuminfo(album_id, sortby='3', page=0):
    url = (
        '%s/r.s?stype=albuminfo&loginUid=0&loginSid=null'
        '&prod=kwplayer_ar_%s&bkprod=kwbook_ar_%s'
        '&source=kwplayer_ar_%s_t18.apk&bksource=kwbook_ar_%s_t18.apk'
        '&corp=kuwo&albumid=%s&pn=%d&rn=20'
        '&show_copyright_off=1&vipver=MUSIC_%s_BCS17&mobi=1&sortby=%s&iskwbook=1'
        % (BASE, VER, VER, VER, VER, album_id, page, VER, sortby)
    )
    return json.loads(get(url))


for kw in ['白眉大侠 单田芳', '乱世枭雄 单田芳']:
    hits = search(kw)
    if not hits:
        print(kw, 'no hit')
        continue
    top = hits[0]
    album = str(top.get('albumId'))
    print('==', kw, '->', top.get('albumName'), album, 'songnum=', top.get('musicNum'))
    for sb in ['3', '']:
        info = albuminfo(album, sb)
        print('  sortby=%r songnum=%r' % (sb, info.get('songnum')))
        for row in (info.get('musiclist') or [])[:5]:
            print('     ', row.get('musicrid'), '|', row.get('name'))
