"""酷我（第二源）搜索/专辑探测：确认能否拿到专辑信息与整本歌曲表。

用途：为 App 的「在线书目」接第二个源做前置验证。
不写入任何项目数据，只打印结果。
"""

import ast
import json
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
    'Chrome/131.0 Mobile Safari/537.36'
)


def get(url, extra_headers=None):
    headers = {'User-Agent': UA}
    if extra_headers:
        headers.update(extra_headers)
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=15) as resp:
        return resp.status, resp.read().decode('utf-8', 'replace')


def parse(body):
    """酷我 r.s 接口返回单引号 JSON，标准 json 解析会炸。"""
    try:
        return json.loads(body)
    except Exception:
        return ast.literal_eval(body)


def main():
    kw = urllib.parse.quote('单田芳')
    status, body = get(
        'http://search.kuwo.cn/r.s?all=%s&ft=album&itemset=web_2013'
        '&client=kt&pn=0&rn=3&rformat=json&encoding=utf8' % kw
    )
    data = parse(body)
    albums = data.get('albumlist') or []
    print('album search status', status, 'SHOW', data.get('SHOW'), 'n', len(albums))
    if albums:
        print('album keys:', sorted(albums[0].keys()))
        for a in albums[:3]:
            print('  ', {k: a.get(k) for k in
                         ('DC_TARGETID', 'NAME', 'ARTIST', 'web_albumpic_short', 'INFO')})

    if not albums:
        return
    aid = albums[0].get('DC_TARGETID')
    print('picked album', aid)

    candidates = [
        'http://search.kuwo.cn/r.s?act=music&albumid=%s&pn=0&rn=5'
        '&rformat=json&encoding=utf8&ft=music' % aid,
        'http://www.kuwo.cn/api/www/album/albumInfo?albumId=%s&pn=1&rn=5' % aid,
        'http://mobi.kuwo.cn/mobi.s?f=web&user=0'
        '&source=kwplayer_ar_[IP]&type=album_info&albumid=%s' % aid,
    ]
    for url in candidates:
        headers = None
        if 'www.kuwo.cn' in url:
            headers = {'csrf': '', 'Referer': 'http://www.kuwo.cn/',
                       'Cookie': 'kw_token='}
        try:
            st, body = get(url, headers)
            print('->', url.split('?')[0], st, len(body), body[:200].replace('\n', ' '))
        except Exception as exc:  # noqa: BLE001 - 探测脚本，任何异常都直接打印
            print('->', url.split('?')[0], 'ERR', str(exc)[:120])


if __name__ == '__main__':
    main()
