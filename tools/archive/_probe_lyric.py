
import json, urllib.parse, urllib.request
UA={'User-Agent':'Mozilla/5.0'}
def get(url):
    h=dict(UA); h['Cookie']='os=pc'; h['Referer']='https://music.163.com/'
    with urllib.request.urlopen(urllib.request.Request(url,headers=h),timeout=12) as r:
        return r.read().decode('utf-8','replace')
def search(kw):
    q=urllib.parse.urlencode({'s':kw,'type':1,'offset':0,'limit':6,'total':'true'})
    d=json.loads(get('https://music.163.com/api/search/get/web?'+q))
    return [(s['id'],s['name'],'/'.join(a['name'] for a in s.get('artists') or []),s.get('duration',0)//1000) for s in (d.get('result') or {}).get('songs') or []]
def lyric(sid):
    q=urllib.parse.urlencode({'os':'pc','id':sid,'lv':-1,'kv':-1,'tv':-1,'rv':-1,'yv':-1,'ytv':-1,'yrv':-1,'cp':'false'})
    d=json.loads(get('https://music.163.com/api/song/lyric/v1?'+q))
    return ((d.get('lrc') or {}).get('lyric') or '').strip()
kws=['instrumental guitar','karaoke version','二泉映月','雨声 白噪音','jazz cafe','piano cover taylor swift',
     'undertale ost','minecraft soundtrack','lofi hip hop','sleep music','纯音乐 钢琴','dj remix 2024']
found=0
for kw in kws:
    try: songs=search(kw)
    except Exception as e:
        print(kw,'search fail'); continue
    for sid,name,art,dur in songs:
        try: body=lyric(sid)
        except Exception: continue
        if body=='':
            print('EMPTY',sid,'|',name,'|',art,dur,'| kw=',kw)
            found+=1
print('empties',found)
