/// 登录态体检 —— cookie 没有 exp，唯一可信的判断是「站方还认不认这串」。
///
/// 为什么要主动问一次：现在的失效标记是**被动**的，只有用户点进某个要登录的
/// 页面、接口回了 400/-460 才会打上；在那之前界面一直写着「已登录」，用户
/// 只会觉得「怎么什么都没了」。打开账号页顺手体检一次，把结论提前摊开。
///
/// 只做能核验的平台：
///   · 网易云 /api/nuser/account/get 匿名可打，未登录回 {"code":200,"account":null}，
///     登录回 account+profile —— 二元可判，2026-11-05 实探。
///   · QQ 的 music.UserInfo.userInfo 对匿名和假 cookie 一律回 req.code 500003，
///     判不出真假，硬猜只会误报，所以给 unknown。
///   · 酷狗网页登录本身就不可用、账号数据口全被 WAF 挡；喜马拉雅只剩登录本身。
/// 返回 unknown 的语义是「没有核验能力」，不是「坏了」。
library;

import 'dart:convert';

import 'account_platform.dart';
import 'recommend.dart' show RecommendGetter, httpGetText;

/// 一次体检的结论。
enum SessionVerdict {
  /// 站方认这串 cookie。
  valid,

  /// 站方明确回「没登录」。
  expired,

  /// 判不出来（没有核验接口 / 网络失败 / 返回形状不认识）。
  unknown,
}

/// 体检结果。[detail] 只给日志和测试看，界面不直接展示。
class SessionCheck {
  const SessionCheck(this.verdict, {this.detail});

  final SessionVerdict verdict;
  final String? detail;

  /// 这个平台到底有没有核验能力（false 时不要据此改任何状态）。
  bool get supported => detail != kSessionUnsupported;

  @override
  String toString() =>
      'SessionCheck(' + verdict.name + ', ' + (detail ?? '-') + ')';
}

/// 「这个平台没有可用的核验接口」的标记串。
const String kSessionUnsupported = 'unsupported';

/// 网易云的账号信息接口。带 MUSIC_U 时回当前账号，不带时 account 为 null。
const String kNeteaseAccountApi = 'https://music.163.com/api/nuser/account/get';

const String _kMobileUa =
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile';

/// 体检一个平台的登录态。[cookie] 是可直接塞进 Cookie 头的串。
Future<SessionCheck> checkAccountSession(
  AccountPlatform platform,
  String? cookie, {
  RecommendGetter get = httpGetText,
}) async {
  if (cookie == null || cookie.trim().isEmpty) {
    return const SessionCheck(SessionVerdict.unknown, detail: '没有 cookie');
  }
  return switch (platform) {
    AccountPlatform.netease => _checkNetease(cookie, get),
    _ => const SessionCheck(
      SessionVerdict.unknown,
      detail: kSessionUnsupported,
    ),
  };
}

Future<SessionCheck> _checkNetease(String cookie, RecommendGetter get) async {
  final uri = Uri.parse(kNeteaseAccountApi);
  final headers = <String, String>{
    'User-Agent': _kMobileUa,
    'Referer': 'https://music.163.com/',
    'Cookie': cookie,
  };
  final String body;
  try {
    body = await get(uri, headers);
  } catch (e) {
    return SessionCheck(SessionVerdict.unknown, detail: '$e');
  }
  final Object? raw;
  try {
    raw = jsonDecode(body);
  } catch (_) {
    return const SessionCheck(SessionVerdict.unknown, detail: '返回不是 JSON');
  }
  if (raw is! Map) {
    return const SessionCheck(SessionVerdict.unknown, detail: '返回不是对象');
  }
  final code = raw['code'];
  if (code is! int || code != 200) {
    return SessionCheck(SessionVerdict.unknown, detail: 'code=$code');
  }
  final account = raw['account'];
  final profile = raw['profile'];
  if (account is Map && account.isNotEmpty) {
    return const SessionCheck(SessionVerdict.valid);
  }
  if (profile is Map && profile.isNotEmpty) {
    return const SessionCheck(SessionVerdict.valid);
  }
  return const SessionCheck(SessionVerdict.expired, detail: '站方回未登录');
}
