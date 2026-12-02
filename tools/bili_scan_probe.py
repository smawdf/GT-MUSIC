#!/usr/bin/env python3
"""临时诊断 4：找「只有 1 条回目、但那一条不是搜索点的那条视频」的实例。

这正是 YG「单一个选集、没有多个回目，却和标题对不上」的候选解释：
bookFromView 里 ugc_season 只摊出 1 条，而那条的 bvid/cid 与当前视频不同。
"""
import importlib.util
import sys
import urllib.parse

spec = importlib.util.spec_from_file_location("bp", "tools/bili_probe.py")
bp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bp)


def search(kw):
    bp.HDRS["Referer"] = f"https://search.bilibili.com/all?keyword={urllib.parse.quote(kw)}"
    for _ in range(4):
        bp.buvid()
        key = bp.mixin_key()
        r = bp.wbi_get("/x/web-interface/wbi/search/type", {
            "search_type": "video", "keyword": kw, "page": 1, "page_size": 50,
            "order": "totalrank"}, key)
        if (r.get("data") or {}).get("result"):
            return r["data"]["result"]
    return []


def main(keywords):
    sys.stdout.reconfigure(encoding="utf-8")
    stat = {"single_ok": 0, "single_mismatch": 0, "multi": 0, "multi_first_other": 0}
    for kw in keywords:
        rows = search(kw)
        print(f"\n### {kw}  {len(rows)} 条")
        for row in rows:
            bvid = row.get("bvid") or ""
            if not bvid:
                continue
            data = (bp.get(
                f"https://api.bilibili.com/x/web-interface/view?bvid={bvid}").get("data") or {})
            if not data:
                continue
            eps = bp.first_episode(data)
            if not eps:
                continue
            cid = str(data.get("cid"))
            head_ok = eps[0][0] == bvid and str(eps[0][1]) == cid
            title = (data.get("title") or "")[:40]
            if len(eps) == 1:
                if head_ok:
                    stat["single_ok"] += 1
                else:
                    stat["single_mismatch"] += 1
                    print(f"  [单集不符] 卡面={title!r}")
                    print(f"     ep1={eps[0][2]!r} bvid={eps[0][0]} cid={eps[0][1]}")
                    print(f"     view:    bvid={bvid} cid={cid}")
            else:
                stat["multi"] += 1
                if not head_ok:
                    stat["multi_first_other"] += 1
    print("\n统计:", stat)


if __name__ == "__main__":
    main(sys.argv[1:] or ["晴天", "周杰伦", "无损音质"])
