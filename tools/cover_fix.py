"""给 assets/audio_db.json 的每本书补封面与 palette。

封面来源：酷我歌曲搜索 `ft=music` 的 `web_albumpic_short`
（形如 `120/s4s73/99/2922634614.jpg`），把开头的尺寸段 `120/` 换成 `500/`
再拼到 `http://img1.kuwo.cn/star/albumcover/` 下。

**必须按 ARTIST 过滤**：只按关键词搜会命中山寨/同名节目 ——
「乱世枭雄」第一条返回的是郭德纲《郭论》的封面，「三国演义」会命中电视剧原声。
所以只接受 ARTIST 落在预期主讲白名单里的结果，否则跳过该条继续往下看。
"""

import json
import os
import sys
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import palette_py  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UA = {'User-Agent': 'Mozilla/5.0', 'Referer': 'http://www.kuwo.cn/'}
CACHE = os.path.join(ROOT, 'tools', 'data', '_cover_cache')

# key -> (搜索关键词, 允许的 ARTIST 白名单)
PLAN = {
    'b1': ('白眉大侠', ('单田芳', '鞍山广播评书')),
    'b2': ('乱世枭雄 单田芳', ('单田芳', '鞍山广播评书')),
    'b3': ('三侠剑 单田芳', ('单田芳', '鞍山广播评书')),
    'b4': ('三国演义 单田芳', ('单田芳', '鞍山广播评书')),
    'b5': ('岳飞传 刘兰芳', ('刘兰芳', '鞍山广播评书')),
    'b6': ('隋唐演义 单田芳', ('单田芳', '鞍山广播评书')),
    'b7': ('童林传 单田芳', ('单田芳', '鞍山广播评书')),
    'b8': ('龙虎风云会 单田芳', ('单田芳', '鞍山广播评书')),
    'b9': ('薛家将 单田芳', ('单田芳', '鞍山广播评书')),
    'b10': ('铁伞怪侠 单田芳', ('单田芳', '鞍山广播评书')),
    'b11': ('燕王扫北 单田芳', ('单田芳', '鞍山广播评书')),
    'b12': ('大唐侠女 刘兰芳', ('刘兰芳', '鞍山广播评书', '酷我相声曲艺')),
}


def get(u, timeout=25):
    with urllib.request.urlopen(urllib.request.Request(u, headers=UA), timeout=timeout) as r:
        return r.read()


def search_pic(kw, artists):
    u = ('http://search.kuwo.cn/r.s?all=%s&ft=music&itemset=web_2013&client=kt'
         '&pn=0&rn=20&rformat=json&encoding=utf8' % urllib.parse.quote(kw))
    d = json.loads(get(u).decode('utf-8', 'replace').replace("'", '"'))
    for it in d.get('abslist') or []:
        artist = it.get('ARTIST') or ''
        short = it.get('web_albumpic_short') or ''
        if not short:
            continue
        if any(a in artist for a in artists):
            return short
    return ''


def big_pic(short):
    path = short.split('/', 1)[1] if '/' in short else short
    return 'http://img1.kuwo.cn/star/albumcover/500/' + path


def main():
    os.makedirs(CACHE, exist_ok=True)
    db = json.load(open(os.path.join(ROOT, 'assets', 'audio_db.json'), encoding='utf-8'))
    for key, (kw, artists) in PLAN.items():
        if key not in db:
            continue
        short = search_pic(kw, artists)
        if not short:
            print('%-4s %-8s 无白名单命中，保留原封面' % (key, db[key]['title']))
            continue
        url = big_pic(short)
        fn = os.path.join(CACHE, key + '.jpg')
        try:
            data = get(url)
            if len(data) < 1024:
                raise ValueError('too small')
            open(fn, 'wb').write(data)
        except Exception as e:
            print('%-4s %-8s 下载失败 %s' % (key, db[key]['title'], e))
            continue
        pal = palette_py.pick_from_file(fn)
        db[key]['cover'] = url
        db[key]['palette'] = pal
        print('%-4s %-8s %7dB accent=%s' % (key, db[key]['title'], len(data), pal['accent'] if pal else '-'))

    out = os.path.join(ROOT, 'assets', 'audio_db.json')
    with open(out, 'w', encoding='utf-8') as f:
        json.dump(db, f, ensure_ascii=False, indent=1, separators=(',', ': '))
    print('已写', out)


if __name__ == '__main__':
    main()
