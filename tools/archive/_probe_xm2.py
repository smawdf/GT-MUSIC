# -*- coding: utf-8 -*-
import sys, io, urllib.request, urllib.error
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
CK={'Cookie':'_xmLog=xm_1; 1&_token=1234567890','Referer':'https://www.ximalaya.com/','User-Agent':'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36'}
def g(u,n=150,h=None):
    hd=dict(CK); hd.update(h or {})
    try:
        r=urllib.request.urlopen(urllib.request.Request(u, headers=hd), timeout=10)
        b=r.read(); return r.status, b[:n].decode('utf-8','replace').replace('\n',' ')
    except urllib.error.HTTPError as e: return e.code, e.read()[:n].decode('utf-8','replace')[:60]
    except Exception as e: return 'ERR', repr(e)[:60]
U=[
 ('cat v2 albums','https://www.ximalaya.com/revision/category/v2/albums?categoryId=3&pageNum=1&pageSize=3&sort=1'),
 ('cat v1 albums','https://www.ximalaya.com/revision/category/albums?categoryId=3&pageNum=1&pageSize=3'),
 ('album detail','https://www.ximalaya.com/revision/album/v1/album?albumId=268402'),
 ('rank v4','https://www.ximalaya.com/revision/rank/v4/ranks'),
 ('rank v2','https://www.ximalaya.com/revision/rank/v2/ranks'),
 ('hot words','https://www.ximalaya.com/revision/search/hotWord'),
 ('album tracks ok','https://www.ximalaya.com/revision/album/v1/getTracksList?albumId=268402&pageNum=1&pageSize=2'),
]
for n,u in U: print('==',n, g(u))
