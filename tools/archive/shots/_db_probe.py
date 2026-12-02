import json
d = json.load(open(r'D:/kaifa/gt_listen/assets/audio_db.json', encoding='utf-8'))
print('books:', len(d))
for k, v in list(d.items())[:2]:
    print(k, json.dumps({kk: vv for kk, vv in v.items() if kk != 'episodes'}, ensure_ascii=False)[:400])
    print('  ep0:', json.dumps(v['episodes'][0], ensure_ascii=False)[:300])
seen = set()
for k, v in d.items():
    for ep in v['episodes'][:3]:
        rid = str(ep.get('rid',''))
        pre = rid.split(':')[0] if ':' in rid else rid[:1]
        seen.add(pre)
print('rid prefixes:', sorted(seen)[:20])