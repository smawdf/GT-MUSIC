import json, urllib.request
UA = 'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36'
def getj(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': UA}), timeout=15) as r:
        return json.loads(r.read().decode('utf-8', 'replace'))
B = 'https://webapi.qtfm.cn'
cid, pid = 456275, 23667361
d = getj(B + '/api/mobile/channels/%s/programs/%s' % (cid, pid))
pi = d.get('programInfo') or {}
au = pi.get('audioUrl')
print('title:', str(pi.get('title'))[:50])
print('duration:', pi.get('duration'), 'playcount:', pi.get('playCount'))
print('audioUrl:', (au or '')[:130])
if au:
    with urllib.request.urlopen(urllib.request.Request(au, headers={'User-Agent': UA}), timeout=25) as r:
        head = r.read(2048)
        print('HTTP', r.status, '->', r.url[:110])
        print('type:', r.headers.get('Content-Type'), 'len:', r.headers.get('Content-Length'))
        print('bytes:', head[:3].hex(), head[:3])

d2 = getj(B + '/api/mobile/player/channels/%s/programs/0?page_index=2' % cid)
print('page2:', d2.get('pageIndex'), 'n=', len(d2.get('programs') or []), 'first=', (d2.get('programs') or [{}])[0].get('title', '')[:40])