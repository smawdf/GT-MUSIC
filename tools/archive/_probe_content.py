# -*- coding: utf-8 -*-
import sys, io, urllib.request, urllib.error, json
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
def get(url, hdr=None, n=200):
    h={'User-Agent':'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36'}
    h.update(hdr or {})
    try:
        r=urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=12)
        b=r.read(); return r.status, b[:n].decode('utf-8','replace').replace('\n',' '), b
    except urllib.error.HTTPError as e:
        return e.code, e.read()[:n].decode('utf-8','replace').replace('\n',' '), b''
    except Exception as e:
        return 'ERR', repr(e)[:100], b''
T=[
 ('163 dj home','https://music.163.com/api/djradio/recommend?limit=3'),
 ('163 dj hot','https://music.163.com/api/djradio/hot?limit=3'),
 ('163 toplist','https://music.163.com/api/toplist'),
 ('kugou search audiobook','http://mobilecdn.kugou.com/api/v3/search/song?keyword=%E8%AF%84%E4%B9%A6&page=1&pagesize=2&showtype=1'),
 ('kugou album detail','http://mobilecdn.kugou.com/api/v3/album/info?albumid=1040822'),
 ('kugou rank list','http://mobilecdn.kugou.com/api/v3/rank/list?apiver=3&plat=0&channel=0&page=1&pagesize=3'),
]
for n,u in T:
    s,b,_=get(u)
    print('==',n,s); print(b[:190])
