"""核对 audio_db.json 里每本书宣称的主讲人 vs 酷我专辑真实 artist/company。

用法: python tools/audit_artists.py
"""
import io
import json
import urllib.parse
import urllib.request

DB = "assets/audio_db.json"
ALBUM = (
    "http://search.kuwo.cn/r.s?stype=albuminfo&albumid={aid}"
    "&vipver=1&encoding=utf8&rformat=json&show_copyright_off=1&rn=1000&pn=0"
)
UA = "Mozilla/5.0 (Linux; Android 9) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36"


def fetch(aid):
    req = urllib.request.Request(ALBUM.format(aid=aid), headers={"User-Agent": UA})
    raw = urllib.request.urlopen(req, timeout=20).read().decode("utf-8", "replace")
    return json.loads(raw.replace("'", '"'))


def clean(v):
    return (v or "").replace("&nbsp;", " ").strip()


def main():
    books = json.load(io.open(DB, encoding="utf-8"))
    print(f"{'id':<4}{'db 主讲':<10}{'db 回数':>6}  {'专辑真实 artist':<28}{'回数':>5}  判定")
    for bid, book in books.items():
        aid = book["albumId"]
        try:
            j = fetch(aid)
        except Exception as exc:  # noqa: BLE001
            print(f"{bid:<4}{book['artist']:<10}  FETCH FAIL {exc}")
            continue
        artist = clean(j.get("artist"))
        company = clean(j.get("company"))
        total = j.get("total") or j.get("songnum") or "?"
        db_artist = book["artist"]
        db_total = len(book["episodes"])
        ok_artist = db_artist.replace(" ", "") in artist.replace(" ", "")
        flag = "OK" if ok_artist else ">>> 主讲人错配"
        if not ok_artist and "单田芳" in db_artist:
            flag = ">>> 错配(应为单田芳)"
        print(
            f"{bid:<4}{db_artist:<10}{db_total:>6}  {artist:<28}{str(total):>5}  {flag}"
        )
        if company:
            print(f"       company={company}")


if __name__ == "__main__":
    main()
