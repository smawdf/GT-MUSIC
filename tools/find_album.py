"""搜酷我专辑，列出候选（含 artist/company/曲数），输出 UTF-8 JSON 便于肉眼核对。

用法: python tools/find_album.py "岳飞传 刘兰芳" [--limit 30]
"""
import io
import json
import sys
import urllib.parse
import urllib.request

SEARCH = (
    "http://search.kuwo.cn/r.s?client=kt&all={kw}&pn=0&rn={rn}&uid=&ver=kwplayer_ar_9.2.2.1"
    "&vipver=1&show_copyright_off=1&newver=1&ft=album&cluster=0&strategy=2012"
    "&encoding=utf8&rformat=json"
)
UA = "Mozilla/5.0 (Linux; Android 9) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36"


def main():
    kw = sys.argv[1] if len(sys.argv) > 1 else "岳飞传 刘兰芳"
    limit = 30
    if "--limit" in sys.argv:
        limit = int(sys.argv[sys.argv.index("--limit") + 1])
    url = SEARCH.format(kw=urllib.parse.quote(kw), rn=limit)
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    raw = urllib.request.urlopen(req, timeout=25).read().decode("utf-8", "replace")
    j = json.loads(raw.replace("'", '"'))
    out = []
    for row in j.get("abslist") or []:
        def c(k):
            return (row.get(k) or "").replace("&nbsp;", " ").strip()

        out.append(
            {
                "albumId": str(row.get("albumid") or row.get("ALBUMID") or ""),
                "name": c("name") or c("NAME"),
                "artist": c("artist") or c("ARTIST"),
                "company": c("company") or c("COMPANY"),
                "total": row.get("total") or row.get("TOTAL"),
                "songcnt": row.get("songcnt") or row.get("SONGCNT"),
                "pub": c("pub") or c("PUB"),
            }
        )
    io.open("tools/data/_album_candidates.json", "w", encoding="utf-8").write(
        json.dumps(out, ensure_ascii=False, indent=2)
    )
    print(f"{len(out)} candidates -> tools/data/_album_candidates.json")
    for a in out:
        print(a["albumId"], a["artist"], "|", a["name"], "|", a["company"])


if __name__ == "__main__":
    main()
