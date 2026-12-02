# -*- coding: utf-8 -*-
import sys, io, urllib.request, urllib.error
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
CK={'Cookie':'_xmLog=xm_1; 1&_token=1234567890abcdef','Referer':'https://www.ximalaya.com/','User-Agent':'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36'}
def get(url, hdr=None, n=200):
    h={'User-Agent':'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36'}
    h.update(hdr or {})
    try:
        r=urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=10)
        b=r.read(); return r.status, b[:n].decode('utf-8','replace').replace('\n',' ')
    except urllib.error.HTTPError as e:
        return e.code, e.read()[:n].decode('utf-8','replace').replace('\n',' ')[:70]
    except Exception as e:
        return 'ERR', repr(e)[:70]
def show(n,u,h=None):
    print('==',n, get(u,h))
show('xm tracksList', 'https://www.ximalaya.com/revision/album/v1/getTracksList?albumId=268402&pageNum=1&pageSize=2', CK)
show('xm albums guess', 'https://www.ximalaya.com/revision/album/v1/album?albumId=268402', CK)
show('xm homepage guess', 'https://www.ximalaya.com/revision/homepage/index', CK)
show('xm category guess', 'https://www.ximalaya.com/revision/category/allCategoryInfo', CK)
show('xm ranking guess', 'https://www.ximalaya.com/revision/rank/v2/ranks', CK)
show('xm search cookie', 'https://www.ximalaya.com/revision/search/main?kw=%E8%AF%84%E4%B9%A6&page=1&rows=3', CK)
show('kugou user rec', 'http://mobilecdn.kugou.com/api/v3/user/recommand?page=1&pagesize=3&userid=0&token=')
show('kugou plist', 'http://mobilecdn.kugou.com/api/v3/plist/index?page=1&pagesize=3')
show('kugou rank list', 'http://mobilecdn.kugou.com/api/v3/rank/list?apiver=3&plat=0&channel=0&page=1&pagesize=3')
