"""飞鸟插件 25 个源里挑出的候选：逐个实测「搜索能不能通」。

这些路径全部来自反编译产物
dump/plugin/src/sources/cn/ms/wai/ting/ 下的 provider 类，
不是猜的。
"""

import json
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36'
)
KW = '单田芳'


def get(url, headers=None, timeout=12):
    h = {'User-Agent': UA, 'Accept': '*/*'}
    if headers:
        h.update(headers)
    req = urllib.request.Request(url, headers=h)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read()
    except Exception as exc:  # noqa: BLE001
        return 'ERR', str(exc).encode()


def show(name, url, headers=None):
    st, raw = get(url, headers)
    body = raw.decode('utf-8', 'replace')
    head = body[:120].replace('\n', ' ')
    print('%-14s %-4s %7d  %s' % (name, st, len(raw), head))
    return body


def main():
    kw = urllib.parse.quote(KW)
    print('== 搜索接口可达性（keyword=%s）' % KW)

    show('喜马-搜索',
         'https://m.ximalaya.com/m-revision/page/search?kw=%s&core=album&page=1&rows=20' % kw,
         {'Accept': 'application/json'})

    show('蜻蜓-搜索',
         'https://webapi.qtfm.cn/api/mobile/search/keyword/%s' % kw,
         {'Accept': 'application/json'})

    show('懒人-搜索',
         'https://m.lrts.me/ajax/searchBook?keyWord=%s&pageSize=15&pageNum=1' % kw,
         {'Accept': 'application/json', 'Referer': 'https://m.lrts.me/'})

    show('悦听吧-搜索', 'https://www.yuetingba.cn/', {'Accept': 'text/html'})

    show('365听-搜索', 'https://app.365ting.com/', {'Accept': 'text/html'})

    show('ysts.cc-首页', 'https://m.ysts.cc/', {'Accept': 'text/html'})

    show('itingshu-首页', 'https://m.itingshu.net/', {'Accept': 'text/html'})

    show('ting13-首页', 'https://m.ting13.cc/', {'Accept': 'text/html'})

    show('tingyou8-首页', 'https://azybk.tingyou8.vip/', {'Accept': 'text/html'})
    show('fmfm-首页', 'https://json.fmfm.pro/', {'Accept': 'application/json'})


if __name__ == '__main__':
    main()
