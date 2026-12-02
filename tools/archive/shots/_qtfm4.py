import json, urllib.request
UA = 'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36'
def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': UA, 'Accept': 'application/json,*/*'})
    with urllib.request.urlopen(req, timeout=12) as r:
        return json.loads(r.read().decode('utf-8', 'replace'))
B = 'https://webapi.qtfm.cn'
d = get(B + '/api/mobile/channels/478975/programs/27287499')
def walk(o, path=''):
    if isinstance(o, dict):
        for k, v in o.items():
            p = path + '.' + k
            if isinstance(v, (dict, list)):
                walk(v, p)
            elif isinstance(v, str) and ('http' in v or 'url' in k.lower() or 'play' in k.lower()):
                print('  %-46s %s' % (p, v[:110]))
    elif isinstance(o, list):
        for i, v in enumerate(o[:2]):
            walk(v, path + '[%d]' % i)
print('top:', list(d.keys()))
walk(d)