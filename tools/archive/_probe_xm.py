# -*- coding: utf-8 -*-
import sys, io, urllib.request, urllib.error
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
def get(url, hdr=None, n=220):
    h={'User-Agent':'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36',
       'Accept':'application/json, text/plain, */*'}
    h.update(hdr or {})
    try:
        r=urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=12)
        b=r.read()
        return r.status, dict(r.headers).get('content-encoding','-'), b[:n].decode('utf-8','replace').replace('\n',' ')
    except urllib.error.HTTPError as e:
        return e.code, '-', e.read()[:n].decode('utf-8','replace').replace('\n',' ')
    except Exception as e:
        return 'ERR','-', repr(e)[:110]
T=[
 ('xm search desktopUA','https://www.ximalaya.com/revision/search/main?kw=%E9%AC%BC%E5%90%B9%E7%81%AF&page=1&rows=3'),
 ('xm m-revision index','https://m.ximalaya.com/m-revision/page/index/queryIndexPageInfo'),
 ('xm mobile album','https://mobile.ximalaya.com/mobile-playpage/album/v1/album?albumId=268402'),
 ('xm passport','https://passport.ximalaya.com/web/login'),
 ('xm revision w/ cookie','https://www.ximalaya.com/revision/search/main?kw=test&page=1&rows=2'),
]
for n,u in T:
    print(n, get(u))
