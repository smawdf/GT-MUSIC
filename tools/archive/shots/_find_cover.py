import json
p = r'D:/kaifa/gt_listen/assets/audio_db.json'
d = json.load(open(p, encoding='utf-8'))
print(type(d), list(d)[:5] if isinstance(d, dict) else len(d))
books = d['books'] if isinstance(d, dict) and 'books' in d else d
hit = None
if isinstance(books, list):
    for b in books:
        if '乱世枭雄' in str(b.get('title', '')):
            hit = b
            break
    print('sample keys:', list(books[0].keys()))
else:
    for k, v in books.items():
        if '乱世枭雄' in str(k) or '乱世枭雄' in str(v):
            hit = (k, v)
            break
print('hit:', json.dumps(hit, ensure_ascii=False)[:600])