"""飞鸟插件里 25 个源的真实搜索入口，逐个匿名实测。

URL 全部照抄反编译产物，只把 jadx 脱敏的 [IP] 换回真实数字版本号。
"""

import re
import urllib.parse
import urllib.request

UA = (
    'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36'
)
KW = '单田芳'


def hit(name, url, headers=None):
    h = {'User-Agent': UA, 'Accept': '*/*'}
    if headers:
        h.update(headers)
    try:
        req = urllib.request.Request(url, headers=h)
        with urllib.request.urlopen(req, timeout=15) as resp:
            body = resp.read()
        text = body.decode('utf-8', 'replace')
        media = len(re.findall(r'https?://[^\s"\'<>]+\.(?:m4a|mp3|aac)', text))
        print('%-12s %-4s %7d media=%d  %s'
              % (name, resp.status, len(body), media, text[:90].replace('\n', ' ')))
        return text
    except Exception as exc:  # noqa: BLE001
        print('%-12s ERR  %s' % (name, str(exc)[:70]))
        return ''


def main():
    kw = urllib.parse.quote(KW)

    hit('懒人-专辑', 'https://m.lrts.me/ajax/searchAlbum?keyWord=%s&pageSize=15&pageNum=1' % kw,
        {'Referer': 'https://m.lrts.me/'})
    hit('懒人-播讲人', 'https://m.lrts.me/ajax/searchAnnouncer?keyWord=%s&pageSize=3&pageNum=1' % kw,
        {'Referer': 'https://m.lrts.me/'})
    hit('悦听吧', 'http://www.yuetingba.cn/Search?type=1&name=%s' % kw)
    hit('i275', 'https://m.i275.com/pc/index/search.html?keyword=%s' % kw)
    hit('酷我听书', 'http://tingshu.kuwo.cn/tingshu/api/search/Search?pn=1&rn=15&type=album'
                    '&version=9.1.0.0&kweexVersion=1.0.2&wd=%s' % kw,
        {'Accept': 'application/json'})
    hit('博看', 'https://es.bookan.com.cn/api/v3/voice/book?instanceId=25304'
                '&keyword=%s&pageNum=1&limitNum=15' % kw, {'Accept': 'application/json'})
    hit('QQ音乐', 'https://c6.y.qq.com/splcloud/fcgi-bin/client_search_cp?w=%s&format=json' % kw,
        {'Accept': 'application/json'})
    hit('ysts.cc', 'https://m.ysts.cc/search.php?searchword=%s' % kw)


if __name__ == '__main__':
    main()
