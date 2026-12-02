import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// 回声听书（m.mekui.com / m.shuyinfm.com）—— 飞鸟里叫「小吟」，是同一个
/// 帝国 CMS 的两套前端域名，音频由 mp3.aikeu.com 供源。
///
/// 和酷我最关键的区别：**回声给的是整段母带**（单回 20–28MB audio/mpeg），
/// 而酷我对「第三方发行」专辑已改成只放 181521 字节的试听片。
///
/// 播放地址必须带签名，算法从飞鸟的 XiaoYinService.java 还原：
///   1. 参数按 key 字母序拼成 act=wapseries&id=..&mod=movie&movieId=..&t=..
///   2. 末尾再接固定密钥段
///   3. 整串取 MD5 作为 token
/// t 是秒级时间戳，所以**签名不能落盘**，每次播放都要现取；
/// 库里因此只存 `bookId:movieId`，直链在播放时换。
/// ─────────────────────────────────────────────────────────────────────────────

class MekuiException implements Exception {
  final String message;
  const MekuiException(this.message);
  @override
  String toString() => '回声听书：$message';
}

class MekuiEndpoints {
  MekuiEndpoints(this._client);

  final HttpClient _client;

  /// 前端域名，按顺序试（同一后端，挂一个换另一个）。
  static const hosts = <String>[
    'https://m.mekui.com',
    'https://m.shuyinfm.com',
  ];

  /// 签名密钥段（源站硬编码常量）。
  static const _secret =
      'token=056a308c515e16b2fe5a5c631319339cbc60a8ee0e03d016';

  // 6s 太长：实测签名口 0.9s 就回来，卡住的多半是死域名，早点换下一条。
  static const _timeout = Duration(seconds: 4);

  static const _ua =
      'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  /// 拼出带签名的接口路径。参数按 key 字母序：act, id, mod, movieId, t。
  static String signedPath(String bookId, String movieId) {
    final t = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final raw =
        'act=wapseries&id=$bookId&mod=movie&movieId=$movieId&t=$t&$_secret';
    final token = md5.convert(utf8.encode(raw)).toString();
    return '/ecmsapi/index.php?act=wapseries&mod=movie'
        '&id=$bookId&movieId=$movieId&t=$t&token=$token';
  }

  /// `bookId:movieId` → 可播直链（自己按 [hosts] 顺序降级）。
  Future<String> resolve(String key) async {
    Object? lastError;
    for (final host in hosts) {
      try {
        return await resolveOn(host, key);
      } catch (e) {
        lastError = e;
      }
    }
    throw MekuiException('$lastError');
  }

  /// 只走指定域名取直链。
  ///
  /// 调度器把两个域名当成两条独立链路（各自记权重），必须用这个入口 ——
  /// 否则每条链路内部又把自己降级一遍，同一个失败会被付两轮请求。
  Future<String> resolveOn(String host, String key) async {
    final parts = key.split(':');
    if (parts.length != 2) {
      throw MekuiException('标识格式应为 bookId:movieId，收到「$key」');
    }
    final path = signedPath(parts[0], parts[1]);
    final body = await _getText('$host$path');
    final map = jsonDecode(body) as Map<String, dynamic>;
    if ('${map['code']}' != '1') {
      throw MekuiException('${map['message'] ?? '接口返回失败'}');
    }
    final data = map['data'] as Map<String, dynamic>?;
    final url = data?['SeriesUrl'] as String?;
    if (url == null || url.isEmpty) {
      throw MekuiException('响应里没有 SeriesUrl');
    }
    return url;
  }

  Future<String> _getText(String url) async {
    final req = await _client.getUrl(Uri.parse(url)).timeout(_timeout);
    req.headers
      ..set(HttpHeaders.userAgentHeader, _ua)
      ..set(HttpHeaders.refererHeader, hosts.first)
      ..set(HttpHeaders.acceptHeader, 'application/json,*/*');
    final resp = await req.close().timeout(_timeout);
    final body = await resp.transform(utf8.decoder).join().timeout(_timeout);
    if (resp.statusCode != 200) {
      throw MekuiException('HTTP ${resp.statusCode}');
    }
    return body;
  }
}
