import json, sys
sys.path.insert(0, r'D:/kaifa/gt_listen/tools')
import mekui
book = '14989'
rows, total = mekui.movielist(book, pagesize=20)
print('book %s: rows=%d count=%s' % (book, len(rows), total))
print('first row:', json.dumps(rows[0], ensure_ascii=False)[:200] if rows else None)
for row in rows[:2]:
    url, title = mekui.series_url(book, row['id'])
    print('  movie=%s title=%s' % (row['id'], title))
    if url:
        print('    url:', url[:110])
        sz, ct = mekui.audio_size(url)
        print('    size=%.2fMB type=%s' % (sz/1048576.0, ct))
    else:
        print('    no url')