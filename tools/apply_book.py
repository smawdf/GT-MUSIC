"""把 tools/data/_book_<id>.json 合入 assets/audio_db.json（只替换指定书的数据块）。

用法: python tools/apply_book.py --book b5
"""
import argparse
import io
import json
import re
import time


def tidy(name):
    """剥掉「《书名》 」前缀与「（欢迎订阅）」这类平台话术后缀。"""
    # 整条被书名号包住的（相声合辑常常如此，《买面茶》就是一段的名字）：
    # 去掉书名号本身，而不是连名字一起删掉。
    whole = re.match(r"^\s*《([^》]+)》\s*$", name)
    if whole:
        name = whole.group(1)
    s = re.sub(r"^\s*《[^》]*》\s*", "", name)
    s = re.sub(r"[（(](欢迎订阅|订阅收听|日更[^）)]*)[）)]\s*$", "", s)
    return s.strip()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--book", required=True)
    args = ap.parse_args()

    db_path = "assets/audio_db.json"
    db = json.load(io.open(db_path, encoding="utf-8"))
    new = json.load(io.open(f"tools/data/_book_{args.book}.json", encoding="utf-8"))

    if not new["episodes"]:
        raise SystemExit("空数据，拒绝写入")

    for ep in new["episodes"]:
        ep["name"] = tidy(ep["name"])

    old = db.get(args.book, {})
    db[args.book] = {
        "albumId": new["albumId"],
        "title": new["title"],
        "artist": new["artist"],
        "total": len(new["episodes"]),
        "episodes": new["episodes"],
        "resolvedAt": int(time.time()),
        "cover": new["cover"],
        # palette 由 tools/regen_palette.dart 重算后回填；先沿用旧值以免出现空档。
        "palette": old.get("palette"),
    }
    io.open(db_path, "w", encoding="utf-8", newline="\n").write(
        json.dumps(db, ensure_ascii=False, indent=1) + "\n"
    )
    print(
        f"{args.book}: {old.get('total')} 回 -> {len(new['episodes'])} 回  "
        f"album {old.get('albumId')} -> {new['albumId']}  "
        f"artist {old.get('artist')} -> {new['artist']}"
    )
    print("第一条:", db[args.book]["episodes"][0])


if __name__ == "__main__":
    main()
