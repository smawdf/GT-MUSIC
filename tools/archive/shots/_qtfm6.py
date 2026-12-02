import json, urllib.request
UA = 'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36'
def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': UA, 'Accept': 'application/json,*/*'})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            return json.loads(r.read().decode('utf-8', 'replace'))
    except Exception as e:
        print('  ERR', url.split('qtfm.cn')[-1][:50], str(e)[:50]); return None
B = 'https://webapi.qtfm.cn'
cid = 456275
c = get(B + '/api/mobile/channels/%s' % cid)
ch = c.get('channel') or {}
print('channel keys:', list(ch.keys()))
for k in ch:
    v = ch[k]
    if not isinstance(v, (dict, list)) and v not in (None, '', 0):
        print('  %-22s %s' % (k, str(v)[:70]))
for suffix in ['/programs', '/programs/0', '/programs/1']:
    d = get(B + '/api/mobile/player/channels/%s%s' % (cid, suffix))
    if d:
        pg = d.get('programs') or []
        print('player%s -> pageIndex=%s size=%s total=%s n=%d' % (suffix, d.get('pageIndex'), d.get('pageSize'), d.get('total'), len(pg)))
        if pg: print('   first:', json.dumps({k: pg[0].get(k) for k in ('programId','id','title','duration')}, ensure_ascii=False)[:160])