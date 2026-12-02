import json, urllib.request
UA = 'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36'
def getj(url):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': UA}), timeout=15) as r:
            return json.loads(r.read().decode('utf-8', 'replace'))
    except Exception as e:
        return {'_err': str(e)[:40]}
B = 'https://webapi.qtfm.cn'
cid = 456275
for c in ['/player/channels/%s/pages/1' % cid, '/player/channels/%s/pages/2' % cid,
          '/channels/%s/pages/1' % cid, '/channels/%s/pages/10' % cid]:
    d = getj(B + '/api/mobile' + c)
    if '_err' in d:
        print('%-40s ERR %s' % (c[-40:], d['_err']))
    else:
        print('%-40s keys=%s' % (c[-40:], list(d.keys())[:8]))
        for k in ('pageIndex', 'pageSize', 'total', 'page'):
            if k in d: print('     %s=%s' % (k, d[k]))
        pg = d.get('programs') or []
        if pg: print('     n=%d first=%s' % (len(pg), str(pg[0].get('title'))[:36]))