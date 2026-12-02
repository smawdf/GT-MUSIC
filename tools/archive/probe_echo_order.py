"""Check whether the echo movielist API returns episodes in ascending order."""
import json
import os
import re
import urllib.request

PATH = os.path.join(os.path.dirname(__file__), '..', 'assets', 'audio_db.json')
db = json.load(open(PATH, encoding='utf-8'))

UA = (
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36'
)
HOST = 'https://m.shuyinfm.com'


def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    return urllib.request.urlopen(req, timeout=12).read().decode('utf-8', 'ignore')


def movielist(book_id, page, pagesize=100):
    url = (
        '%s/ecmsapi/index.php?mod=movie&act=movielist&id=%s&page=%d&pagesize=%d'
        % (HOST, book_id, page, pagesize)
    )
    return json.loads(get(url))


for key in ['b1', 'b3']:
    book = db[key]
    rid = (book.get('episodes') or [{}])[0].get('rid', '')
    book_id = rid.split(':')[0] if ':' in rid else rid
    print('==', key, book.get('title'), 'bookId', book_id)
    for page in (1, 2):
        data = movielist(book_id, page)
        rows = data.get('data', {}).get('moielist') or []
        if not rows:
            print('   page', page, 'empty')
            continue
        print('   page', page, 'n=%d' % len(rows),
              'first=', (rows[0].get('name') or rows[0].get('title')),
              '| last=', (rows[-1].get('name') or rows[-1].get('title')))
