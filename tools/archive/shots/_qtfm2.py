import json, urllib.request
UA = 'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36'
def probe(url):
    req = urllib.request.Request(url, headers={'User-Agent': UA, 'Accept': 'application/json,*/*'})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            body = r.read().decode('utf-8', 'replace')
            print('%-70s %s %6d %s' % (url[-68:], r.status, len(body), body[:180].replace(chr(10), ' ')))
    except Exception as e:
        print('%-70s ERR %s' % (url[-68:], str(e)[:80]))
B = 'https://webapi.qtfm.cn'
for u in [
    B + '/api/mobile/program/27287499',
    B + '/api/v1/program/27287499',
    B + '/api/mobile/channel/478975',
    B + '/api/v1/channels/478975/programs',
    B + '/api/mobile/channel/478975/programs?page=1&pagesize=5',
]:
    probe(u)