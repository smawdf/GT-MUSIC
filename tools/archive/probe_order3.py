"""Audit every album the home feed can show: are its tracks in ascending order?"""
import json
import re
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36'
)
BASE = 'http://mobi.kuwo.cn'
VER = '9.1.0.0'

KEYWORDS = ['评书', '相声', '公案', '侠义', '神怪', '民间故事']
ARTISTS = ['单田芳', '袁阔成', '田连元', '刘兰芳', '连丽如', '王玥波', '郭德纲', '刘宝瑞']


def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    return urllib.request.urlopen(req, timeout=12).read().decode('utf-8', 'ignore')


def search(kw, rn):
    url = (
        'http://tingshu.kuwo.cn/tingshu/api/search/Search'
        '?pn=1&rn=%d&type=album&version=%s&kweexVersion=1.0.2&wd=%s'
        % (rn, VER, urllib.parse.quote(kw))
    )
    data = json.loads(get(url))
    return (data.get('data') or {}).get('data') or []


def albuminfo(album_id, page=0, rn=6):
    url = (
        '%s/r.s?stype=albuminfo&loginUid=0&loginSid=null'
        '&prod=kwplayer_ar_%s&bkprod=kwbook_ar_%s'
        '&source=kwplayer_ar_%s_t18.apk&bksource=kwbook_ar_%s_t18.apk'
        '&corp=kuwo&albumid=%s&pn=%d&rn=%d'
        '&show_copyright_off=1&vipver=MUSIC_%s_BCS17&mobi=1&sortby=3&iskwbook=1'
        % (BASE, VER, VER, VER, VER, album_id, page, rn, VER)
    )
    return json.loads(get(url))


def tail_no(name):
    m = re.search(r'(\d{1,4})\s*$', name or '')
    return int(m.group(1)) if m else None


albums = {}
for kw in KEYWORDS:
    try:
        for row in search(kw, 24):
            albums[str(row.get('albumId'))] = row.get('albumName')
    except Exception as exc:  # noqa: BLE001
        print('search fail', kw, exc)
for who in ARTISTS:
    try:
        for row in search(who, 6):
            albums[str(row.get('albumId'))] = row.get('albumName')
    except Exception as exc:  # noqa: BLE001
        print('search fail', who, exc)

print('albums:', len(albums))
bad = []
for album_id, name in albums.items():
    try:
        rows = albuminfo(album_id).get('musiclist') or []
    except Exception:  # noqa: BLE001
        continue
    nums = [tail_no(r.get('name')) for r in rows]
    nums = [n for n in nums if n is not None]
    if len(nums) < 3:
        continue
    if nums != sorted(nums):
        bad.append((album_id, name, nums[:6], rows[0].get('name')))

print('descending / unordered albums:', len(bad))
for item in bad[:30]:
    print('  ', item[0], item[1], item[2], '| first =', item[3])
