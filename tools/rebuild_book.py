"""从一个酷我专辑重建 audio_db 里某本书的数据块，并抽样验证可播性。

用法:
  python tools/rebuild_book.py --album 10280665 --book b5 --samples 4
  python tools/rebuild_book.py --album 10280665 --book b5 --artist 刘兰芳

酷我 `stype=album` 每页只肯给 10 条，所以必须翻页；返回顺序是按热度，
不是回次，所以回次从曲名 `第N回` 解析后重排 —— 否则第 7 回会排在第三个。
只打印结论并写 tools/data/_book_<id>.json，不改 assets/audio_db.json。
"""
import argparse
import io
import json
import re
import sys
import urllib.request

UA = {"User-Agent": "Mozilla/5.0 (Linux; Android 9) Chrome/120 Mobile Safari/537.36"}
# 酷我这接口的 pn 是**页码**（每页固定 10 条），不是偏移量 —— 传 pn=10 会直接
# 落到第 100 条以后并返回空页。所以要一页一页翻。
ALBUM_SONGS = (
    "http://search.kuwo.cn/r.s?stype=album&albumid={aid}&rn=10&pn={pn}"
    "&encoding=utf8&rformat=json&show_copyright_off=1&vipver=1"
)
ALBUM_INFO = (
    "http://search.kuwo.cn/r.s?stype=albuminfo&albumid={aid}&vipver=1&encoding=utf8"
    "&rformat=json&show_copyright_off=1&rn=1000&pn=0"
)

sys.path.insert(0, "tools")
from verify_catalog import chain_sizes  # noqa: E402

EP_RE = re.compile(r"第\s*(\d{1,4})\s*回")


def as_json(url):
    raw = urllib.request.urlopen(
        urllib.request.Request(url, headers=UA), timeout=30
    ).read()
    return json.loads(raw.decode("utf-8", "replace").replace("'", '"'))


def clean(v):
    return (v or "").replace("&nbsp;", " ").strip()


def fetch_songs(aid, want):
    """翻页抓全量曲目。服务端每页固定 10 条，且顺序是按热度乱序的。"""
    seen = {}
    pn = 0
    total = want or 0
    while pn < 100:
        body = as_json(ALBUM_SONGS.format(aid=aid, pn=pn))
        page = body.get("abslist") or []
        total = int(float(body.get("TOTAL") or total or 0))
        if not page:
            break
        for row in page:
            rid = re.sub(
                r"\D", "", str(row.get("MUSICRID") or row.get("MP3RID") or "")
            )
            if rid and rid not in seen:
                seen[rid] = row
        pn += 1
        if total and len(seen) >= total:
            break
    return list(seen.values())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--album", required=True)
    ap.add_argument("--book", required=True)
    ap.add_argument("--samples", type=int, default=4)
    ap.add_argument("--artist", default="")
    args = ap.parse_args()

    info = as_json(ALBUM_INFO.format(aid=args.album))
    declared = int(float(info.get("total") or 0))
    rows = fetch_songs(args.album, declared or 500)

    parsed = []
    for row in rows:
        rid = re.sub(r"\D", "", str(row.get("MUSICRID") or row.get("MP3RID") or ""))
        name = clean(row.get("NAME"))
        m = EP_RE.search(name)
        parsed.append(
            {
                "rid": rid,
                "name": name,
                "duration": int(float(row.get("DURATION") or 0)),
                "order": int(m.group(1)) if m else 10_000 + len(parsed),
            }
        )
    parsed.sort(key=lambda e: (e["order"], e["name"]))

    episodes = [
        {
            "index": i + 1,
            "rid": e["rid"],
            "name": e["name"],
            "duration": e["duration"],
        }
        for i, e in enumerate(parsed)
        if e["rid"]
    ]

    print("== 专辑信息")
    print("  name   =", clean(info.get("name")))
    print("  artist =", clean(info.get("artist")))
    print("  company=", clean(info.get("company")))
    print(f"  声明 {declared} 回，抓到 {len(rows)} 条，去重后可用 {len(episodes)} 回")
    print("  pic    =", info.get("pic"), " pay =", info.get("pay"))

    if not episodes:
        print("!! 没抓到曲目")
        return

    ordered = all(e["order"] < 10_000 for e in parsed)
    print("  回次解析：", "全部命中 `第N回`" if ordered else "!! 有曲名没有回次，检查排序")

    idxs = {0, len(episodes) - 1}
    step = max(1, len(episodes) // max(1, args.samples))
    idxs |= {min(len(episodes) - 1, step * i) for i in range(1, args.samples + 1)}
    print("== 抽样可播性（四链路取最大字节）")
    worst = None
    for i in sorted(idxs):
        ep = episodes[i]
        try:
            sizes = chain_sizes(ep["rid"])
        except Exception as exc:  # noqa: BLE001
            print(f"  回{ep['index']:<4} {ep['rid']}  ERR {exc}")
            continue
        best = max(sizes.values()) if sizes else 0
        worst = best if worst is None else min(worst, best)
        verdict = "OK" if best > 2_000_000 else "!! 只有试听片"
        print(f"  回{ep['index']:<4} {ep['rid']}  最大 {best/1048576:.2f}MB  {verdict}")

    title = clean(info.get("name"))
    payload = {
        "albumId": args.album,
        "title": re.sub(r"[（(][^）)]*[）)]", "", title.split("：")[-1]).strip()
        or args.book,
        "artist": args.artist or clean(info.get("artist")),
        "company": clean(info.get("company")),
        "cover": "http://img1.kuwo.cn/star/albumcover/500/"
        + re.sub(r"^\d+/", "", str(info.get("pic") or "")),
        "total": len(episodes),
        "episodes": episodes,
    }
    out = f"tools/data/_book_{args.book}.json"
    io.open(out, "w", encoding="utf-8").write(
        json.dumps(payload, ensure_ascii=False, indent=1)
    )
    print("== 写盘", out)
    if worst is not None and worst < 2_000_000:
        print("!! 抽样里有试听片，这个专辑不能整本换上去")


if __name__ == "__main__":
    main()
