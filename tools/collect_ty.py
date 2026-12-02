"""Collect the tingyou.fm listening catalogue into a candidate pool."""

import json
import sys
import time

sys.path.insert(0, "tools")
import ty_client as T  # noqa: E402

KEYWORDS = [
    "评书", "单田芳", "刘兰芳", "袁阔成", "王玥波", "田连元", "连丽如",
    "郭德纲", "张悦楷", "李庆丰", "孙一", "关永超", "刘宝瑞", "侯宝林",
    "相声", "有声小说", "白眉大侠", "岳飞传", "隋唐演义", "三国演义",
    "水浒传", "杨家将", "童林传", "薛家将", "西游记", "封神演义",
    "乱世枭雄", "大明英烈", "济公传", "大八义", "小八义", "雍正剑侠图",
    "东汉演义", "西汉演义", "七侠五义", "三侠五义", "说岳全传",
    "大明演义", "永乐剑侠", "龙图公案", "拍案惊奇", "古今奇案",
]

MAX_PAGES = 12


def collect():
    pool = {}
    for i, kw in enumerate(KEYWORDS, 1):
        got = 0
        for page in range(1, MAX_PAGES + 1):
            try:
                r = T.search(kw, page)
            except Exception as e:  # noqa: BLE001
                print(f"  ! {kw} p{page} {e}")
                break
            items = r.get("results") or []
            for b in items:
                bid = b.get("id")
                if not bid:
                    continue
                prev = pool.get(bid)
                if prev is None or (b.get("count") or 0) > (prev.get("count") or 0):
                    pool[bid] = {**b, "hit": kw}
                got += 1
            if not r.get("has_more") or not items:
                break
            time.sleep(0.25)
        print(f"[{i}/{len(KEYWORDS)}] {kw}: total={r.get('total') if 'r' in dir() else '?'} picked={got}")

    rows = sorted(pool.values(), key=lambda b: -(b.get("count") or 0))
    with open("tools/data/_ty_pool.json", "w", encoding="utf-8") as f:
        json.dump(rows, f, ensure_ascii=False, indent=1)
    print(f"\nunique albums: {len(rows)}")
    for b in rows[:40]:
        print(f"  {b['id']:>12} {b.get('count'):>5}回  {(b.get('teller') or '-')[:16]:<16} {(b.get('title') or '')[:46]}")
    return rows


if __name__ == "__main__":
    collect()
