"""tingyou.fm (听友FM) listening API client.

All /api/h5/listening/* endpoints answer plain JSON and only need a Referer;
the /api/web/* endpoints need the AES-GCM + HMAC signature and are not used here.

    GET  /api/h5/listening/rank?section=latest&page=1
    GET  /api/h5/listening/album/{album_id}
    GET  /api/h5/listening/chapters/{album_id}
    POST /api/h5/listening/search   {"keyword": ..., "page": 1}
    POST /api/h5/listening/play     {"album_id": ..., "chapter_idx": ...}
"""

import json
import time
import urllib.parse
import urllib.request
import uuid

BASE = "https://appp.fdhtbz.cn/api/h5/listening"
REFERER = "https://tingyou.fm/listening"
UA = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)


def _headers(json_body=False):
    h = {
        "accept": "application/json",
        "origin": "https://tingyou.fm",
        "referer": "https://tingyou.fm/listening",
        "user-agent": UA,
    }
    if json_body:
        h["content-type"] = "application/json"
    return h


def _get(path, params=None, tries=3):
    url = BASE + path
    if params:
        url += "?" + "&".join(f"{k}={urllib.parse.quote(str(v))}" for k, v in params.items())
    last = None
    for i in range(tries):
        try:
            req = urllib.request.Request(url, headers=_headers())
            with urllib.request.urlopen(req, timeout=20) as r:
                return json.loads(r.read().decode("utf-8"))
        except Exception as e:  # noqa: BLE001 - retry any transport hiccup
            last = e
            time.sleep(0.4 * (i + 1))
    raise RuntimeError(f"GET {path} failed: {last}")


def _post(path, body, tries=3):
    data = json.dumps(body).encode("utf-8")
    last = None
    for i in range(tries):
        try:
            req = urllib.request.Request(BASE + path, data=data, headers=_headers(True), method="POST")
            with urllib.request.urlopen(req, timeout=25) as r:
                return json.loads(r.read().decode("utf-8"))
        except Exception as e:  # noqa: BLE001
            last = e
            time.sleep(0.4 * (i + 1))
    raise RuntimeError(f"POST {path} failed: {last}")


def rank(section="latest", page=1):
    return _get("/rank", {"section": section, "page": page})


def album(album_id):
    return _get(f"/album/{album_id}")


def chapters(album_id):
    return _get(f"/chapters/{album_id}")


def search(keyword, page=1):
    return _post("/search", {"keyword": keyword, "page": page})


def play_url(album_id, chapter_idx):
    return _post("/play", {"album_id": str(album_id), "chapter_idx": chapter_idx}).get("play_url")


if __name__ == "__main__":
    import sys

    if len(sys.argv) > 1 and sys.argv[1] == "search":
        kw = sys.argv[2]
        r = search(kw)
        print("has_more", r.get("has_more"), "n", len(r.get("results", [])))
        for b in r.get("results", []):
            print(f"  {b.get('id')}  {b.get('count'):>5}回  {b.get('teller') or '-':<16} {b.get('title')}")
    elif len(sys.argv) > 1 and sys.argv[1] == "url":
        print(play_url(sys.argv[2], int(sys.argv[3])))
    else:
        r = rank()
        print(json.dumps(r, ensure_ascii=False)[:500])
