import json, sys
sys.path.insert(0, r'D:/kaifa/gt_listen/tools')
import mekui
rows = mekui.search('单田芳', 3)
print('search rows:', len(rows))
if rows:
    print('row keys:', list(rows[0].keys())[:20])
    print('row0:', json.dumps(rows[0], ensure_ascii=False)[:400])