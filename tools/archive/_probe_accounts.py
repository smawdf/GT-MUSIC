# -*- coding: utf-8 -*-
import sys, io, urllib.request, urllib.error, json, ssl
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
UA={'User-Agent':'Mozilla/5.0 (Linux; Android 13; 2211133C) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Mobile Safari/537.36'}
def get(url, hdr=None, n=300):
    h=dict(UA); h.update(hdr or {})
    try:
        r=urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=12)
        b=r.read()
        return r.status, len(b), b[:n].decode('utf-8','replace').replace('\n',' ')
    except urllib.error.HTTPError as e:
        return e.code, -1, e.read()[:n].decode('utf-8','replace').replace('\n',' ')
    except Exception as e:
        return 'ERR', -1, repr(e)[:120]
tests=[
 ('xmly search v2','https://www.ximalaya.com/revision/search/main?kw=%E9%AC%BC%E5%90%B9%E7%81%AF&page=1&rows=3'),
 ('xmly m discover','https://mobile.ximalaya.com/mobile/discovery/v3/recommend'),
 ('xmly home html','https://www.ximalaya.com/'),
 ('xmly openapi','https://open.ximalaya.com/'),
 ('netease personalized','https://music.163.com/api/personalized/playlist?limit=6&offset=0&total=true'),
 ('netease search','https://music.163.com/api/search/get/web?s=%E9%AC%BC%E5%90%B9%E7%81%AF&type=1&limit=3'),
 ('QQ musicu hall','https://u.y.qq.com/cgi-bin/musicu.fcg?format=json&data=%7B%22req_0%22%3A%7B%22module%22%3A%22musicConcentrate.MusicHallSvr%22%2C%22method%22%3A%22GetFirstPage%22%2C%22param%22%3A%7B%22From%22%3A%22myqq%22%2C%22Size%22%3A6%7D%7D%7D'),
 ('QQ musicu bare','https://u.y.qq.com/cgi-bin/musicu.fcg'),
 ('kugou search','http://mobilecdn.kugou.com/api/v3/search/song?keyword=%E9%AC%BC%E5%90%B9%E7%81%AF&page=1&pagesize=3&showtype=1'),
 ('kugou home','http://mobiles.kugou.com/api/v5/home/index?apiver=5&plat=0&channel=0'),
]
for name,u in tests:
    s,l,body=get(u)
    print('%-20s %-4s %-7s %s' % (name, s, l, body[:200]))
