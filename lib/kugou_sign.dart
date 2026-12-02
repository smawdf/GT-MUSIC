import 'dart:convert';

import 'package:crypto/crypto.dart';

/// 酷狗网页端接口的参数签名（与 LX-N / lx-music 同一套做法）。
///
/// 服务端校验的不是固定 token，而是**参数本身**：
///
///   signature = md5(secret + 参数按名排序后的 k=v 拼接 + body + secret)
///
/// 因此同一组参数永远算出同一个签名（无时间因子）；clienttime / mid 只是
/// 普通参数，用来躲「同一串参数被反复打」的频率控制。
const String _kWebSecret = 'NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt';

/// 给 [query] 算签名。传入的必须是**未编码**的原始 k=v&k=v 串；
/// 顺序无所谓（内部按参数名排序，与服务端一致）。
String kugouSignature(String query, {String body = ''}) {
  final parts = query.split('&').where((e) => e.isNotEmpty).toList()..sort();
  final raw = _kWebSecret + parts.join() + body + _kWebSecret;
  return md5.convert(utf8.encode(raw)).toString();
}

/// 在查询串尾部追加 signature（服务端按收到的原文重算，别再做别的编码）。
String kugouSignedQuery(String query) =>
    query + '&signature=' + kugouSignature(query);
