"""试两条「能不能不登录就播」的路子。

1. 蜻蜓：网页端播放接口要带 cookie（JS 里 axios 开了 withCredentials），
   先访问 m.qtfm.cn 拿游客 cookie，再问 player 接口。
2. 懒人：直接问 getPlayPath，看是否给出直链。
"""

import json
import urllib.parse
import urllib.request
from http.cookiejar import CookieJar

UA = (
    'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36'
)


def opener():
    jar = CookieJar()
    o = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
    o.addheaders = [('User-Agent', UA), ('Accept', '*/*')]
    return o, jar


def qtfm():
    o, jar = opener()
    try:
        o.open('https://m.qtfm.cn/', timeout=20).read()
    except Exception as exc:  # noqa: BLE001
        print('  首页失败', exc)
    print('  拿到 cookie:', [c.name for c in jar])

    cid, pid = 450982, 23072488
    urls = [
        'https://webapi.qtfm.cn/api/mobile/player/channels/%d/programs/%d' % (cid, pid),
        'https://webapi.qtfm.cn/api/mobile/player/channels/%d/pages/1' % cid,
    ]
    for u in urls:
        try:
            b = o.open(u, timeout=20).read().decode('utf-8', 'replace')
            d = json.loads(b)
            first = (d.get('programs') or [{}])[0]
            print('  %-58s canPlay=%s audio=%s'
                  % (u.split('/api/')[1][:56], first.get('canPlay'),
                     first.get('audioUrl') or first.get('url')))
        except Exception as exc:  # noqa: BLE001
            print('  %-58s ERR %s' % (u.split('/api/')[1][:56], str(exc)[:40]))


def lrts():
    aid, tid = '95056843', ''
    base = ('https://m.lrts.me/ajax/getPlayPath?entityId=%s&entityType=1'
            '&opType=1&sections=[1]&type=0&section=1&id=%s')
    for u in (base % (aid, tid), base % (aid, '1')):
        try:
            b = urllib.request.urlopen(
                urllib.request.Request(u, headers={'User-Agent': UA,
                                                   'Referer': 'https://m.lrts.me/'}),
                timeout=20).read().decode('utf-8', 'replace')
            print('  %s' % b[:200])
        except Exception as exc:  # noqa: BLE001
            print('  ERR %s' % str(exc)[:60])


def main():
    print('== 蜻蜓：带游客 cookie 问 player 接口')
    qtfm()
    print('== 懒人：匿名问 getPlayPath')
    lrts()


if __name__ == '__main__':
    main()
