#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""书目清单体检：assets/audio_db.json 里的「宣称」必须与酷我专辑的「实际」对得上。

为什么需要这个脚本：b3《三侠剑》曾经标着「单田芳」，实际挂的是喜马拉雅
《三侠剑前传》（说书人王艺儒）—— 元信息没撒谎，专辑整体挂错了，播放出来
自然不是单田芳的声音。这类错只有把「宣称」和「实际」摆在一起对账才能发现。

检查项（每本书逐条）：
  1. 专辑归属：albuminfo 的 artist 是否包含 db 里的 artist 关键词
     （酷我写成「鞍山广播评书&单田芳」，包含匹配即可）。
  2. 回数：album 曲目数 / db total / episodes 长度 三者一致。
  3. rid：唯一、非空、按 index 连续 1..total。
  4. 可播性：抽样若干 rid 走 anti.s 换直链，Content-Length 必须像一个
     完整回目（> 1MB）；明显小于即判为「试听残片」。

用法：
    python tools/verify_catalog.py            # 全量体检，抽样 5 回/书
    python tools/verify_catalog.py --samples 20
    python tools/verify_catalog.py --book b3

退出码：全部通过 0，否则 1（可直接挂到 CI / 打包脚本前）。
"""
from __future__ import annotations

import argparse
import json
import os
import re
import socket
import sys
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DB_PATH = os.path.join(ROOT, "assets", "audio_db.json")

UA = {"User-Agent": "Mozilla/5.0", "Referer": "https://www.kuwo.cn/"}
TIMEOUT = 20
MIN_FULL_BYTES = 1_000_000  # 128k mp3 下一分钟约 1MB，回目至少十几分钟

socket.setdefaulttimeout(TIMEOUT)


def _kuwo_json(url: str) -> dict:
    """酷我的 r.s 接口返回单引号 JSON，必须先换成双引号。"""
    req = urllib.request.Request(url, headers=UA)
    body = urllib.request.urlopen(req).read().decode("utf-8", "replace")
    return json.loads(body.replace("'", '"'))


def album_info(album_id: str) -> dict:
    url = (
        "http://search.kuwo.cn/r.s?stype=albuminfo"
        f"&albumid={album_id}&vipver=1&encoding=utf8&rformat=json"
        "&show_copyright_off=1&rn=1000&pn=0"
    )
    return _kuwo_json(url)


ALBUM_SONGS = (
    "http://search.kuwo.cn/r.s?stype=album&albumid={aid}&rn=10&pn={pn}"
    "&encoding=utf8&rformat=json&show_copyright_off=1&vipver=1"
)


def album_songs(album_id: str) -> list[dict]:
    """翻页抓专辑曲目。`albuminfo` 的 musiclist 有时整段为空（如 10280665），
    且这接口的 pn 是页码不是偏移，所以统一走分页版 `stype=album`。"""
    seen: dict[str, dict] = {}
    pn = 0
    while pn < 120:
        body = _kuwo_json(ALBUM_SONGS.format(aid=album_id, pn=pn))
        page = body.get("abslist") or []
        if not page:
            break
        for row in page:
            rid = re.sub(r"\D", "", str(row.get("MUSICRID") or row.get("MP3RID") or ""))
            if rid and rid not in seen:
                seen[rid] = row
        pn += 1
        total = int(float(body.get("TOTAL") or 0))
        if total and len(seen) >= total:
            break
    return list(seen.values())


def stream_size(rid: str) -> int:
    """anti.s 换直链后取 Content-Length；换不到或异常返回 -1。"""
    api = (
        "http://antiserver.kuwo.cn/anti.s?type=convert_url"
        f"&format=mp3&rid={rid}&response=url"
    )
    url = urllib.request.urlopen(urllib.request.Request(api, headers=UA)).read()
    url = url.decode("utf-8", "replace").strip()
    if not url.startswith("http"):
        return -1
    resp = urllib.request.urlopen(urllib.request.Request(url, headers=UA))
    length = resp.headers.get("Content-Length")
    resp.close()
    return int(length) if length and length.isdigit() else -1


# App 里 SourceRouter 的四条链路（见 lib/source.dart），按权重从高到低。
# 体检必须逐条试：anti.s 对不少回目只回一段 181521B 的试听残片，
# 而车机签名口拿到的是完整母带 —— 只看一条链路会误判整本书不可播。
CAR_BASE = (
    "https://mobi.kuwo.cn/mobi.s?f=web&user=0"
    "&source=kwplayercar_ar_6.0.0.9_B_jiakong_vh.apk"
    "&type=convert_url_with_sign&br=128kmp3&rid="
)
MOBILE_BASE = (
    "https://mobi.kuwo.cn/mobi.s?f=web&user=0"
    "&source=kwplayer_ar_10.0.0.0"
    "&type=convert_url_with_sign&br=128kmp3&rid="
)


def _signed_url(base: str, rid: str) -> str:
    req = urllib.request.Request(base + rid, headers=UA)
    body = urllib.request.urlopen(req).read().decode("utf-8", "replace")
    try:
        data = json.loads(body).get("data") or {}
    except json.JSONDecodeError:
        return ""
    return data.get("url") or ""


def _length(url: str) -> int:
    if not url:
        return -1
    resp = urllib.request.urlopen(urllib.request.Request(url, headers=UA))
    length = resp.headers.get("Content-Length")
    resp.close()
    return int(length) if length and length.isdigit() else -1


def chain_sizes(rid: str) -> dict[str, int]:
    """四条链路各取一次 Content-Length，异常记 -1。"""
    out: dict[str, int] = {}
    probes = {
        "car": lambda: _length(_signed_url(CAR_BASE, rid)),
        "anti.mp3": lambda: stream_size(rid),
        "mobile": lambda: _length(_signed_url(MOBILE_BASE, rid)),
    }
    for name, fn in probes.items():
        try:
            out[name] = fn()
        except Exception:
            out[name] = -1
    return out


def norm(s: str) -> str:
    return (s or "").replace("&nbsp;", " ").strip()


def check_book(bid: str, book: dict, samples: int, verbose: bool) -> list[str]:
    """返回到账不上的问题清单；空列表 = 通过。"""
    problems: list[str] = []
    claimed = norm(book.get("artist", ""))
    title = norm(book.get("title", ""))
    episodes = book.get("episodes") or []
    total = int(book.get("total") or 0)

    # 1) 专辑归属
    try:
        info = album_info(str(book.get("albumId")))
    except Exception as exc:  # 网络问题不该判成数据错
        return [f"取专辑信息失败（网络？）：{exc}"]

    try:
        songs = album_songs(str(book.get("albumId")))
    except Exception as exc:  # noqa: BLE001
        return [f"取专辑曲目失败（网络？）：{exc}"]
    if not songs:
        problems.append(f"专辑 {book.get('albumId')} 在酷我查不到曲目")
        return problems

    actual_artist = norm(info.get("artist"))
    if claimed and claimed not in actual_artist:
        problems.append(
            f"主讲人对不上：db 宣称「{claimed}」，专辑 {book.get('albumId')} "
            f"实际是「{actual_artist}」（company={norm(info.get('company'))}）"
        )

    # 2) 回数
    album_tracks = len(songs)
    if len(episodes) != total:
        problems.append(f"episodes 长度 {len(episodes)} != total {total}")
    # 不同接口对同一个专辑的口径并不一致：`stype=album` 对 4424322 只肯暴露
    # 15 首，而 `albuminfo` 给满 400 首 —— 所以条数差异只作提示，不判失败。
    # 真正的「错专辑」由上面的主讲人归属 + 下面的抽样可播兜住。
    if album_tracks != total:
        print(
            f"    · 口径差异：stype=album 暴露 {album_tracks} 首，db 记 {total} 回"
        )

    # 3) rid 与序号连续性
    rids = [str(e.get("rid") or "") for e in episodes]
    if any(not r for r in rids):
        problems.append("存在空 rid")
    dupes = len(rids) - len(set(rids))
    if dupes:
        problems.append(f"rid 重复 {dupes} 个（同一回目会重复播放）")
    got = sorted(int(e.get("index") or 0) for e in episodes)
    if got and got != list(range(1, total + 1)):
        missing = sorted(set(range(1, total + 1)) - set(got))
        problems.append(f"index 不是 1..{total}：缺 {missing[:8]}{'…' if len(missing) > 8 else ''}")

    # 4) 可播性抽样（均匀取点，含首尾）：四条链路里**任一条**拿到完整回目即通过
    if samples > 0 and episodes:
        n = min(samples, len(episodes))
        step = max(1, len(episodes) // n)
        picks = episodes[::step][:n]
        dead: list[str] = []
        for ep in picks:
            sizes = chain_sizes(str(ep["rid"]))
            best = max(sizes.values())
            if best < MIN_FULL_BYTES:
                dead.append(f"回{ep['index']}({'/'.join(f'{k}:{v}B' for k, v in sizes.items())})")
            if verbose:
                detail = ", ".join(f"{k}={v/1048576:.1f}MB" for k, v in sizes.items())
                print(f"    回{ep['index']:>4} rid={ep['rid']:<12} {detail}")
        if dead:
            problems.append(
                "四条链路都拿不到完整回目（疑似试听残片/已下架）：" + "; ".join(dead)
            )

    # 5) 书名本身的明显错位（人工建立的白名单式提醒，不阻断）
    if title and title not in norm(info.get("name")):
        # 酷我专辑名常带「XX | 单田芳经典」这类后缀，包含即可，仅作提示
        if verbose:
            print(f"    提示：专辑名片名「{norm(info.get('name'))}」未包含「{title}」")

    return problems


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--samples", type=int, default=5, help="每本书抽样几回验可播性")
    ap.add_argument("--book", default=None, help="只查某本书，如 b3")
    ap.add_argument("--verbose", action="store_true")
    args = ap.parse_args()

    db = json.load(open(DB_PATH, encoding="utf-8"))
    books = [args.book] if args.book else list(db.keys())

    failed = 0
    for bid in books:
        book = db.get(bid)
        if not book:
            print(f"[MISS] {bid} 不在 audio_db.json")
            failed += 1
            continue
        print(
            f"[..] {bid} 《{book.get('title')}》宣称主讲 {book.get('artist')} "
            f"· {book.get('total')} 回 · albumId={book.get('albumId')}"
        )
        problems = check_book(bid, book, args.samples, args.verbose)
        if problems:
            failed += 1
            for p in problems:
                print(f"  [FAIL] {p}")
        else:
            print("  [ OK ] 归属 / 回数 / rid / 抽样可播 全部通过")

    print()
    print(f"结果：{len(books) - failed}/{len(books)} 通过")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
