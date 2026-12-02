
import json, urllib.request
UA = {'User-Agent':'Mozilla/5.0','Referer':'https://music.163.com/','Cookie':'os=pc'}
def get(path, q=''):
    url = 'https://music.163.com' + path + (('?' + q) if q else '')
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=15) as r:
        return r.status, r.read().decode('utf-8','replace')
for path, q in [('/api/playlist/detail','id=3778678'), ('/api/v6/playlist/detail','id=3778678&n=1000&s=8')]:
    try:
        st, body = get(path, q)
        d = json.loads(body)
        pl = d.get('result') or d.get('playlist') or {}
        tr = pl.get('tracks') or []
        print(path, st, 'code', d.get('code'), 'name', pl.get('name'), 'trackCount', pl.get('trackCount'), 'tracks', len(tr))
        if tr:
            s = tr[0]
            print('   first', s.get('name'), s.get('id'), [a.get('name') for a in s.get('artists') or []], s.get('duration'))
    except Exception as e:
        print('ERR', path, e)
# toplist 里的 prv 歌单能否出曲
st, body = get('/api/toplist/detail')
d = json.loads(body)
tl = (d.get('list') or [None])[0]
print('toplist0', {k: tl.get(k) for k in ('id','name','coverImgUrl','trackCount','updateFrequency')} if tl else None)
