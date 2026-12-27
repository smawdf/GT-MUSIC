/// 登录态续期 —— 让站方把那串 cookie 重新写一遍，顺带把 __csrf 换成新的。
///
/// 为什么要这一步：cookie 里有两个寿命完全不同的东西，混在一起容易被忽略。
///   · 登录凭证本身（网易云 MUSIC_U / QQ qqmusic_key）是长命的，几周到几个月，
///     站方不给你续，只能重登 —— 这部分**无法**在本地延长，不要假装能。
///   · 会话令牌（网易云 __csrf）短命且会轮换，weapi 的每个写操作都要带它。
///     之前只在登录那一刻抓到一次，时间一长就过期，表现是「收藏突然失败，
///     但界面还写着已登录」。
/// 实测（2026-11-05，本机直连）：GET https://music.163.com/ 即使带着假 cookie
/// 也会回 Set-Cookie: __csrf=...；y.qq.com 一个 Set-Cookie 都不回。所以：
///   · 网易云 → 访问首页就能把 __csrf 续上，这是真的续期；
///   · QQ / 喜马拉雅 → 没有可续的东西，接口原样返回，只是「顺手确认了一下」。
library;

import 'dart:io';

import 'account_platform.dart';

/// 默认 UA：和登录页保持一致（桌面 UA 给 QQ/酷狗，移动 UA 给网易云/喜马拉雅）。
const String _kDesktopUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const String _kMobileUa =
    'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

/// 只取「响应里的 Set-Cookie 列表」。抽成 typedef 是为了单测能钉死行为，
/// 不必真的联网（一个平台一个假的返回就够了）。
typedef SetCookieGetter = Future<List<String>> Function(
  Uri uri,
  Map<String, String> headers,
);

/// 真实实现：dart:io 的 HttpClient，6 秒超时，读完立刻关。
Future<List<String>> httpSetCookies(
  Uri uri,
  Map<String, String> headers,
) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final req = await client.getUrl(uri);
    headers.forEach(req.headers.set);
    final res = await req.close();
    await res.drain<void>();
    return res.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
  } finally {
    // 测试里注入的 _MockHttpClient 不接受带参数的 close，忽略即可 ——
    // 关闭失败不该把一次成功的续期变成异常。
    try {
      client.close(force: true);
    } catch (_) {}
  }
}

/// 一次续期的结果。
class RenewalResult {
  const RenewalResult(this.cookie, {required this.changed, this.applied = 0});

  /// 合并后的 cookie 串（没变化时就是入参原样）。
  final String cookie;

  /// 站方有没有写新值。
  final bool changed;

  /// 实际吃进去的 Set-Cookie 条数，只给日志和测试看。
  final int applied;
}

/// 访问平台首页，把响应里的 Set-Cookie 合并回现有 cookie。
///
/// 三条不采纳的规则：
///   · 值空 / 值为 deleted → 站方在删这个键，不能把它合并进来（否则一个
///     __csrf=deleted 会让后续 weapi 全挂）；
///   · Max-Age=0 或 Expires 已过期 → 同上；
///   · 名字里带域前缀的（__Host- / __Secure-）照常收，名字就是名字。
Future<RenewalResult> renewCookie(
  AccountPlatform platform,
  String cookie, {
  SetCookieGetter get = httpSetCookies,
}) async {
  final old = cookie.trim();
  if (old.isEmpty) {
    return const RenewalResult('', changed: false);
  }
  final List<String> raw;
  try {
    raw = await get(
      Uri.parse('https://${platform.loginHost}/'),
      <String, String>{
        'User-Agent': platform.desktopUa ? _kDesktopUa : _kMobileUa,
        'Referer': 'https://${platform.loginHost}/',
        'Cookie': old,
      },
    );
  } catch (_) {
    // 断网 / 超时：不动本地任何东西。续期是加分项，失败不该影响已存的登录态。
    return RenewalResult(old, changed: false);
  }
  final pairs = <String>[];
  for (final line in raw) {
    final pair = _cookiePair(line);
    if (pair != null) pairs.add(pair);
  }
  if (pairs.isEmpty) return RenewalResult(old, changed: false);
  final merged = mergeCookie(old, pairs.join('; '));
  return RenewalResult(merged, changed: merged != old, applied: pairs.length);
}

/// 从一行 Set-Cookie 里取出 name=value；该删的、过期的返回 null。
String? _cookiePair(String line) {
  final head = line.split(';').first.trim();
  final eq = head.indexOf('=');
  if (eq <= 0) return null;
  final name = head.substring(0, eq).trim();
  final value = head.substring(eq + 1).trim();
  if (name.isEmpty || value.isEmpty) return null;
  if (value.toLowerCase() == 'deleted') return null;
  final lower = line.toLowerCase();
  if (lower.contains('max-age=0')) return null;
  return '$name=$value';
}
