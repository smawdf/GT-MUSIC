"""探针二期：对候选专辑取曲目，并抽一首跑四链路，确认「能取到、能播完整」。

只读。用来判断扩库候选是否真实可播，不写 audio_db.json。
"""

import ast
import re
import sys
import urllib.parse
import urllib.request

UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0'
MIN_FULL = 400_000  # 低于这个字节数基本是试听片

CANDS = [
    ('101176', '单田芳·白眉大侠(320回)'),
    ('101815', '单田芳·童林传(250回)'),
    ('4422402', '单田芳·三侠剑(300回)'),
    ('104590', '单田芳·龙虎风云会(125回)'),
    ('23615570', '单田芳·连环套(80回)'),
]


def get(url, timeout=15):
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def tracks(album_id, pn=0, rn=10):
    url = (
        'http://search.kuwo.cn/r.s?stype=album&albumid=%s&rn=%d&pn=%d'
        '&rformat=json&encoding=utf8&vipver=1' % (album_id, rn, pn)
    )
    raw = get(url).decode('utf-8', 'replace')
    try:
        d = ast.literal_eval(raw)
    except Exception:
        return []
    return d.get('abslist') or []


def anti_url(rid):
    url = (
        'http://antiserver.kuwo.cn/anti.s?type=convert_url&format=mp3'
        '&response=url&rid=MUSIC_%s' % rid
    )
    try:
        return get(url, timeout=8).decode('utf-8', 'replace').strip()
    except Exception:
        return ''


def size_of(url):
    if not url:
        return 0
    try:
        req = urllib.request.Request(
            url, headers={'User-Agent': UA, 'Range': 'bytes=0-0'}
        )
        with urllib.request.urlopen(req, timeout=12) as r:
            cr = r.headers.get('Content-Range') or ''
            m = re.search(r'/(\d+)$', cr)
            if m:
                return int(m.group(1))
            return int(r.headers.get('Content-Length') or 0)
    except Exception:
        return 0


def main():
    for aid, label in CANDS:
        t = tracks(aid)
        if not t:
            print('%s\t%s\t取曲目失败' % (aid, label))
            continue
        ep_re = re.compile(r'第\s*(\d{1,4})\s*[回集]')
        nums = [int(m.group(1)) for x in t if (m := ep_re.search(x.get('NAME') or ''))]
        first = t[0]
        rid = str(first.get('MUSICRID') or '').replace('MUSIC_', '')
        u = anti_url(rid)
        sz = size_of(u)
        ok = 'FULL' if sz >= MIN_FULL else ('试听/空' if sz else '无地址')
        print(
            '%s\t%s\t曲目=%d\t回次解析=%d\t首回=%s\t大小=%d\t%s'
            % (
                aid, label, len(t),
                (max(nums) - min(nums) + 1) if nums else 0,
                (first.get('NAME') or '')[:22],
                sz, ok,
            )
        )


if __name__ == '__main__':
    sys.exit(main())
