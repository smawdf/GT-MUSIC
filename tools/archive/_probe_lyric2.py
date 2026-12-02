
import json, urllib.parse, urllib.request
UA={'User-Agent':'Mozilla/5.0'}
def get(url):
    h=dict(UA); h['Cookie']='os=pc'; h['Referer']='https://music.163.com/'
    with urllib.request.urlopen(urllib.request.Request(url,headers=h),timeout=12) as r:
        return r.read().decode('utf-8','replace')
def lyric(sid):
    q=urllib.parse.urlencode({'os':'pc','id':sid,'lv':-1,'kv':-1,'tv':-1,'rv':-1,'yv':-1,'ytv':-1,'yrv':-1,'cp':'false'})
    d=json.loads(get('https://music.163.com/api/song/lyric/v1?'+q))
    return ((d.get('lrc') or {}).get('lyric') or '')
for sid,name in [(20110049,'River Flows In You'),(22091746,'Take Five'),(1985294127,'Autumn Leaves')]:
    print('==',name,repr(lyric(sid)[:120]))
