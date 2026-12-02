/// QQ 音乐登录态的派生字段：uin 与 g_tk。
///
/// QQ 的网页接口分两类：
///   · 匿名口（c.y.qq.com 的 fcg 系列、musicu 的部分模块）—— comm 里
///     `g_tk=5381`、`uin=0` 就够，见 music_qq.dart。
///   · 账号口（「我喜欢」「每日30首」）—— comm 必须带真实 uin 与 g_tk，
///     且 g_tk 是用登录后 cookie 里的 skey 算出来的。
///
/// skey 在 QQ 音乐就是 cookie 的 `qqmusic_key`（老接口写作 `qm_keyst`），
/// g_tk 的算法与 qzone 那套一致（hash33）：
///
///     h = 5381
///     for (c in skey.codeUnits) { h += (h << 5) + c; h &= 0xffffffff; }
///     g_tk = h & 0x7fffffff
///
/// 这里只做纯计算，不发请求，单测可以直接钉住。
library;

import 'account_platform.dart';

/// hash33 —— g_tk 的算法本体。
///
/// 每一步都截回 32 位：Dart 的 int 是 64 位，不截断的话左移五次就溢到
/// 高位去了，算出来的 g_tk 与网页端不一致（服务端会当作未登录）。
int qqHash33(String s) {
  var h = 5381;
  for (final c in s.codeUnits) {
    h += (h << 5) + c;
    h &= 0xffffffff;
  }
  return h & 0x7fffffff;
}

/// 从 cookie 里取 QQ 号。
///
/// 尝试四个键：桌面站写 `uin`，部分入口写 `p_uin`（带 `o` 前缀的 openid
/// 形态，要剥掉那个 o），微信登录写 `wxuin`，老的 `luin` 也认。只接受纯数字
/// —— 拿不到数字宁可不带，也别把一串 openid 塞进 uin 字段。
String? qqUin(String cookie) {
  for (final k in const <String>['uin', 'p_uin', 'wxuin', 'luin']) {
    final v = cookieValue(cookie, k);
    if (v == null) continue;
    final t = v.startsWith('o') || v.startsWith('O') ? v.substring(1) : v;
    if (RegExp(r'^[0-9]+$').hasMatch(t)) return t;
  }
  return null;
}

/// 登录用的 skey：新版写 qqmusic_key，老版写 qm_keyst，两个都认。
String? qqSkey(String cookie) =>
    cookieValue(cookie, 'qqmusic_key') ?? cookieValue(cookie, 'qm_keyst');

/// 一次 QQ 账号请求要的全部凭据。缺任何一项都无法构造 comm。
class QqSession {
  const QqSession({
    required this.cookie,
    required this.uin,
    required this.skey,
  });

  final String cookie;
  final String uin;
  final String skey;

  /// comm 里的 g_tk。
  int get gTk => qqHash33(skey);

  /// cookie 里凭据不全（未登录 / 只有半截）时返回 null。
  static QqSession? fromCookie(String? cookie) {
    final c = (cookie ?? '').trim();
    if (c.isEmpty) return null;
    final uin = qqUin(c);
    final skey = qqSkey(c);
    if (uin == null || skey == null || skey.isEmpty) return null;
    return QqSession(cookie: c, uin: uin, skey: skey);
  }
}
