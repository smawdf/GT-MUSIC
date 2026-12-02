import json, urllib.request, urllib.parse
UA = 'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36'
def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': UA, 'Accept': 'application/json,*/*'})
    with urllib.request.urlopen(req, timeout=15) as r:
        return r.status, r.read().decode('utf-8', 'replace')
kw = urllib.parse.quote('单田芳')
st, body = get('https://webapi.qtfm.cn/api/mobile/search/keyword/%s' % kw)
d = json.loads(body)
print('status', st, 'top keys', list(d.keys()))
all_ = d.get('all') or {}
print('total', all_.get('total'))
rows = all_.get('data') or []
print('rows', len(rows))
for r in rows[:3]:
    print(json.dumps(r, ensure_ascii=False)[:500])