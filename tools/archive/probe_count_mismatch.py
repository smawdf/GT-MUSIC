"""比对「卡片上印的集数（album 搜索的 musiccnt）」与「albuminfo 真给到的集表长度」。

首页卡片集数取 musiccnt，点开之后集表取 albuminfo.songnum + musiclist。
两者若不一致，用户看到的就是「数字和内容对不上」。
"""

import ast
import json
import sys
import urllib.parse
import urllib.request

HDR = {
    "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
    "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
    "Referer": "https://www.kuwo.cn/",
}
BASE = "https://search.kuwo.cn"


def get(url, timeout=15):
    req = urllib.request.Request(url, headers=HDR)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read().decode("utf-8", "replace")


def loose(text):
    try:
        return json.loads(text)
    except Exception:
        return ast.literal_eval(text)


def search(kw, n=40):
    q = urllib.parse.quote(kw)
    url = (
        "%s/r.s?all=%s&ft=album&itemset=web_2013&client=kt"
        "&pn=0&rn=%d&rformat=json&encoding=utf8" % (BASE, q, n)
    )
    return loose(get(url)).get("albumlist") or []


def info_page(album_id, pn, rn=200):
    url = (
        "%s/r.s?stype=albuminfo&loginUid=0&loginSid=null&albumid=%s"
        "&pn=%d&rn=%d&mobi=1&sortby=3&iskwbook=1&rformat=json&encoding=utf8"
        % (BASE, album_id, pn, rn)
    )
    return loose(get(url))


def main():
    seen = set()
    rows = []
    for kw in ["评书", "相声", "公案", "侠义", "神怪", "民间故事"]:
        for a in search(kw):
            aid = str(a.get("albumid"))
            if aid in seen:
                continue
            seen.add(aid)
            rows.append((aid, a.get("name"), a.get("artist"), a.get("musiccnt")))
        if len(rows) >= 30:
            break

    bad = 0
    for aid, name, artist, cnt in rows[:30]:
        claimed = int(cnt or 0)
        try:
            first = info_page(aid, 0)
            songnum = int(first.get("songnum") or 0)
            got = len(first.get("musiclist") or [])
            pages = (songnum + 199) // 200
            total = got
            for pn in range(1, pages):
                total += len(info_page(aid, pn).get("musiclist") or [])
        except Exception as e:
            print("%-10s claimed=%-4d ERROR %s" % (aid, claimed, e))
            bad += 1
            continue
        flag = ""
        if claimed != songnum or total != songnum:
            flag = "  <-- 不一致"
            bad += 1
        print(
            "%-10s claimed=%-4d songnum=%-4d 实取=%-4d %s / %s%s"
            % (aid, claimed, songnum, total, name, artist, flag)
        )

    print("\n%d / %d 不一致" % (bad, min(len(rows), 30)))


if __name__ == "__main__":
    sys.exit(main())
