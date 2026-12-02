#!/usr/bin/env python3
"""临时诊断 3：playurl 的 dash.audio 里到底有几条音轨，pickAudioUrl 选中的是哪条。

pickAudioUrl（lib/bili.dart:391）只按 bandwidth 降序取第一条。若视频是多音轨
投稿（原唱/伴奏、国语/粤语），"带宽最高"不等于"默认那条"。
"""
import importlib.util
import json
import sys

spec = importlib.util.spec_from_file_location("bp", "tools/bili_probe.py")
bp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bp)


def audio_tracks(bvid, cid):
    key = bp.mixin_key()
    r = bp.wbi_get("/x/player/wbi/playurl", {
        "bvid": bvid, "cid": cid, "qn": "80", "fnval": "4048",
        "fnver": "0", "fourk": "1", "try_look": "1",
        "gaia_source": "prefer-ua"}, key)
    if r.get("code") != 0:
        return f"code={r.get('code')} {r.get('message')}"
    data = r.get("data") or {}
    dash = data.get("dash") or {}
    rows = []
    for t in dash.get("audio") or []:
        rows.append({
            "id": t.get("id"), "bw": t.get("bandwidth"),
            "codecs": t.get("codecs"), "mime": t.get("mimeType"),
        })
    dur = dash.get("duration")
    out = [f"  dash.duration={dur}s  audio条数={len(rows)}"]
    for t in sorted(rows, key=lambda x: -(x["bw"] or 0)):
        out.append(f"    id={t['id']} bw={t['bw']} codecs={t['codecs']}")
    if rows:
        top = max(rows, key=lambda x: x["bw"] or 0)
        out.append(f"  pickAudioUrl 会选: id={top['id']} bw={top['bw']}")
    return "\n".join(out)


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    bp.buvid()
    # 用户实测里出现过的单集样本 + 一批不同分区
    samples = [
        ("BV1k1Gcz9ETR", "38060361347", "【4K Hi-Res】晴天-周杰伦"),
        ("BV1nnWFzGEJQ", "32524668370", "周杰伦——《晴天》"),
        ("BV1vwyizXEtW", "43804853004", "把天气染成晴天…（part 是 lv_0_ 文件名）"),
        ("BV1sNpWz2Ekh", "32366071045", "TOP登陆少年组合《晴天》演唱会"),
    ]
    for bvid, cid, label in samples:
        print("-" * 70)
        print(f"{label}  {bvid} / cid={cid}")
        print(audio_tracks(bvid, cid))


if __name__ == "__main__":
    main()
