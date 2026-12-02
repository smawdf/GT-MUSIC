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
cases = ['/player/channels/%s/programs/30' % cid, '/player/channels/%s/programs/60' % cid,
         '/player/channels/%s/programs/0?pageIndex=2' % cid, '/player/channels/%s/programs/0?page=2' % cid,
         '/player/channels/%s/programs/0?pagesize=100' % cid, '/channels/%s/programs/0' % cid]
for c in cases:
    d = getj(B + '/api/mobile' + c)
    if '_err' in d:
        print('%-42s ERR %s' % (c[-42:], d['_err']))
    else:
        pg = d.get('programs') or []
        print('%-42s page=%s size=%s total=%s n=%2d first=%s' % (c[-42:], d.get('pageIndex'), d.get('pageSize'), d.get('total'), len(pg), str((pg[0] if pg else {}).get('title'))[:28]))