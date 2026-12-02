/// 网络图片的请求头。
///
/// 网易云图床（`music.126.net`）按 **User-Agent** 拦人：Dart HttpClient 默认的
/// `Dart/3.4.4 (dart:io)` 一律 403，换浏览器 UA 立刻 200；`Referer` 不是关键
/// （2026-10-27 在 gt2 模拟器里用三种组合实测）。表现就是「每日推荐」一栏全是
/// 占位音符，而同一套组件渲染的歌单封面正常 —— 因为歌单封面来自别的域名。
const String kBrowserUserAgent =
    'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

/// 只给网易云图床加头：别的源没有这条规矩，别把 UA 乱塞给人家。
Map<String, String> imageHeadersFor(String url) => url.contains('music.126.net')
    ? const <String, String>{'User-Agent': kBrowserUserAgent}
    : const <String, String>{};
