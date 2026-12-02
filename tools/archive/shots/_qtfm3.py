import json, urllib.request
UA = 'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36'
def probe(url):
    req = urllib.request.Request(url, headers={'User-Agent': UA, 'Accept': 'application/json,*/*'})
    try:
        with urllib.request.urlopen(req, timeout=12) as r:
            b = r.read().decode('utf-8', 'replace')
            print('%-56s %s %6d %s' % (url.split('qtfm.cn')[-1][:56], r.status, len(b), b[:150].replace(chr(10), ' ')))
            return b
    except Exception as e:
        print('%-56s ERR %s' % (url.split('qtfm.cn')[-1][:56], str(e)[:60]))
        return ''
B = 'https://webapi.qtfm.cn'
cid, pid = 478975, 27287499
probe(B + '/api/mobile/channels/%d' % cid)
for p in ['/api/mobile/channels/%d/programs' % cid, '/api/mobile/player/channels/%d/programs/%d' % (cid, pid), '/api/mobile/programs/%d' % pid, '/api/v1/programs/%d' % pid, '/api/mobile/channels/%d/programs/%d' % (cid, pid)]:
    probe(B + p)