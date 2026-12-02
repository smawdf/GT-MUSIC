#!/usr/bin/env python3
"""临时诊断：确认 B 站搜索结果「标题」与实际开播回目是否一致。

复现 lib/bili_catalog.dart 的取数口径：
  search/type(wbi) -> bvid   （封面卡标题 = 搜索 title）
  view(bvid)       -> bookFromView 摊出的集表（ugc_season 优先，否则 pages）
第一条回目就是 App 点开后真正播的那条音轨（_startBook 默认 ep = 1）。
"""
import hashlib
import json
import sys
import time
import urllib.parse
import urllib.request

UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/[IP] Safari/537.36")
HDRS = {"User-Agent": UA, "Referer": "https://search.bilibili.com/all",
        "Origin": "https://search.bilibili.com",
        "Accept": "application/json, text/plain, */*"}
TAB = [46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49,
       33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40, 61,
       26, 17, 0, 1, 60, 51, 30, 4, 22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36,
       20, 34, 44, 52]
COOKIE = ""


def get(url):
    req = urllib.request.Request(url, headers=dict(HDRS, Cookie=COOKIE))
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.loads(r.read().decode("utf-8", "replace"))


def buvid():
    global COOKIE
    d = get("https://api.bilibili.com/x/frontend/finger/spi")["data"]
    COOKIE = f"buvid3={d['b_3']}; buvid4={d['b_4']}"


def mixin_key():
    d = get("https://api.bilibili.com/x/web-interface/nav")["data"]["wbi_img"]
    key = ""
    for u in (d["img_url"], d["sub_url"]):
        key += u.rsplit("/", 1)[-1].split(".")[0]
    return "".join(key[i] for i in TAB[:32])


def enc(v):
    return urllib.parse.quote(str(v), safe="~-._")


def wbi_get(path, params, key):
    p = {k: str(v).translate({ord(c): None for c in "!'()*"}) for k, v in params.items()}
    p["wts"] = int(time.time())
    q = "&".join(f"{enc(k)}={enc(p[k])}" for k in sorted(p))
    q += "&w_rid=" + hashlib.md5((q + key).encode()).hexdigest()
    return get(f"https://api.bilibili.com{path}?{q}")


def first_episode(data):
    """mirror of bookFromView: ugc_season 优先，其次 pages。"""
    eps = []
    season = data.get("ugc_season")
    if isinstance(season, dict):
        for sec in season.get("sections") or []:
            for ep in (sec or {}).get("episodes") or []:
                bvid = ep.get("bvid") or data.get("bvid")
                title = (ep.get("title") or "").strip()
                pages = ep.get("pages") or []
                if pages:
                    for pg in pages:
                        eps.append((bvid, pg.get("cid"), (pg.get("part") or title)))
                else:
                    eps.append((bvid, ep.get("cid"), title))
    if not eps:
        for pg in data.get("pages") or []:
            eps.append((data.get("bvid"), pg.get("cid"), pg.get("part") or ""))
    return eps


def main(kw):
    kw_q = urllib.parse.quote(kw)
    HDRS["Referer"] = f"https://search.bilibili.com/all?keyword={kw_q}"
    r = {}
    for attempt in range(4):
        buvid()
        key = mixin_key()
        r = wbi_get("/x/web-interface/wbi/search/type", {
            "search_type": "video", "keyword": kw, "page": 1, "page_size": 30,
            "order": "totalrank"}, key)
        if (r.get("data") or {}).get("result"):
            break
        print(f"[retry {attempt}] {json.dumps(r.get('data'), ensure_ascii=False)[:120]}")
        time.sleep(1.5)
    if r.get("code") != 0 or not (r.get("data") or {}).get("result"):
        print(json.dumps(r, ensure_ascii=False)[:1200])
    rows = (r.get("data") or {}).get("result") or []
    print(f"keyword={kw!r}  hits={len(rows)}  code={r.get('code')}")
    for row in rows:
        bvid = row.get("bvid") or ""
        title = (row.get("title") or "").replace('<em class="keyword">', "").replace("</em>", "")
        if not bvid:
            continue
        v = get(f"https://api.bilibili.com/x/web-interface/view?bvid={bvid}")
        data = v.get("data") or {}
        if not data:
            continue
        eps = first_episode(data)
        season = (data.get("ugc_season") or {})
        print("-" * 78)
        print(f"卡面标题 : {title}")
        print(f"view标题 : {data.get('title')}   videos(分P)={data.get('videos')}  cid={data.get('cid')}")
        print(f"合集     : id={season.get('id')} title={season.get('title')!r} "
              f"集数={len(eps)}")
        if eps:
            print(f"实际开播 : ep1={eps[0][2]!r} cid={eps[0][1]} bvid={eps[0][0]}")
            print(f"           ep2={eps[1][2]!r} ..." if len(eps) > 1 else "")
            same = (eps[0][0] == bvid and str(eps[0][1]) == str(data.get('cid')))
            print(f"是否就是这条视频本身: {same}")
        time.sleep(0.25)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main(sys.argv[1] if len(sys.argv) > 1 else "晴天")
