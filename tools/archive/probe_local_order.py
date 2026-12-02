"""Check stored episode order in assets/audio_db.json (local library)."""
import json
import os
import re

PATH = os.path.join(os.path.dirname(__file__), '..', 'assets', 'audio_db.json')
db = json.load(open(PATH, encoding='utf-8'))


def rid_no(rid):
    m = re.search(r':(\d+)$', rid or '')
    return int(m.group(1)) if m else None


for key, book in db.items():
    eps = book.get('episodes') or []
    if not eps:
        continue
    first, last = eps[0], eps[-1]
    nums = [rid_no(e.get('rid')) for e in eps]
    nums = [n for n in nums if n is not None]
    asc = nums == sorted(nums)
    desc = nums == sorted(nums, reverse=True)
    flag = 'ASC' if asc else ('DESC' if desc else 'MIXED')
    print('%s %-18s n=%-4d %-5s first=%s | last=%s' % (
        key, book.get('title', '')[:16], len(eps), flag,
        first.get('name', '')[:16] or first.get('rid'),
        last.get('name', '')[:16] or last.get('rid'),
    ))
