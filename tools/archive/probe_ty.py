"""Probe playability of tingyou.fm albums: sample the first / middle / last chapter
and report the byte size of each resolved stream."""

import json
import sys
import urllib.request

sys.path.insert(0, "tools")
import ty_client as T  # noqa: E402

MIN_FULL = 400_000


def size_of(url):
    req = urllib.request.Request(url, headers={"user-agent": T.UA, "referer": "https://tingyou.fm/", "range": "bytes=0-0"})
    with urllib.request.urlopen(req, timeout=25) as r:
        cr = r.headers.get("content-range") or ""
        if "/" in cr:
            return int(cr.split("/")[-1]), r.headers.get("content-type")
        return int(r.headers.get("content-length") or 0), r.headers.get("content-type")


def probe(album_id, chapters=None):
    if chapters is None:
        chapters = T.chapters(album_id).get("chapters") or []
    if not chapters:
        return {"id": album_id, "n": 0, "samples": [], "verdict": "empty"}
    idxs = sorted({1, max(1, len(chapters) // 2), len(chapters)})
    samples = []
    for i in idxs:
        try:
            u = T.play_url(album_id, i)
            sz, ct = size_of(u)
            samples.append({"idx": i, "bytes": sz, "ct": ct, "ok": sz >= MIN_FULL})
        except Exception as e:  # noqa: BLE001
            samples.append({"idx": i, "err": type(e).__name__ + ":" + str(e)[:40], "ok": False})
    ok = sum(1 for s in samples if s.get("ok"))
    return {"id": album_id, "n": len(chapters), "samples": samples, "verdict": f"{ok}/{len(samples)}"}


if __name__ == "__main__":
    ids = sys.argv[1:]
    if not ids:
        rows = json.load(open("tools/data/_ty_pool.json", encoding="utf-8"))
        ids = [str(r["id"]) for r in rows[:0]]
    for aid in ids:
        r = probe(aid)
        det = " ".join(f"{s['idx']}:{s.get('bytes', s.get('err','?'))}" for s in r["samples"])
        print(f"{aid:>12} n={r['n']:<5} {r['verdict']:<5} {det}")
