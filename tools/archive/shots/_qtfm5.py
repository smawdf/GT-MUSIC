import json, urllib.request, urllib.parse
UA = 'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36'
def get(url, raw=False):
    req = urllib.request.Request(url, headers={'User-Agent': UA, 'Accept': 'application/json,*/*'})
    with urllib.request.urlopen(req, timeout=15) as r:
        b = r.read()
        return b if raw else json.loads(b.decode('utf-8', 'replace'))
B = 'https://webapi.qtfm.cn'
kw = urllib.parse.quote('白眉大侠')
d = get(B + '/api/mobile/search/keyword/%s' % kw)
ch = (d.get('channels') or {})
print('channels keys:', list(ch.keys())[:6])
rows = ch.get('data') or []
print('channel rows:', len(rows))
for r in rows[:4]:
    print('  ch=%s count=%s title=%s' % (r.get('id'), r.get('program_count') or r.get('count'), str(r.get('title'))[:50]))
if rows:
    cid = rows[0]['id']
    c = get(B + '/api/mobile/channels/%s' % cid)
    prog = ((c.get('channel') or {}).get('programs') or [])
    print('channel %s programs_inline=%d' % (cid, len(prog)))
    pid = None
    if prog:
        pid = prog[0].get('id') or prog[0].get('programId')
    if pid:
        det = get(B + '/api/mobile/channels/%s/programs/%s' % (cid, pid))
        pi = det.get('programInfo') or {}
        au = pi.get('audioUrl')
        print('  pid=%s title=%s' % (pid, str(pi.get('title'))[:40]))
        print('  audioUrl:', (au or '')[:120])
        if au:
            req = urllib.request.Request(au, headers={'User-Agent': UA}, method='GET')
            with urllib.request.urlopen(req, timeout=20) as rr:
                head = rr.read(4096)
                print('  final=%s' % rr.url[:100])
                print('  status=%s type=%s len_hdr=%s first_bytes=%s' % (rr.status, rr.headers.get('Content-Type'), rr.headers.get('Content-Length'), head[:8].hex()))