import 'dart:convert';
import 'dart:io';

import 'source.dart';

/// 酷我直链实时解析（三条链路，各算一个独立音源）。
///
/// 酷我 CDN 返回的是**带时效签名的临时链**（实测数小时后 410 Gone），
/// 所以清单里只存 rid（musicrid），播放前用签名接口现换直链。
/// rid 是稳定的，直链是易腐的 —— 这就是 web 版与 Flutter 版共用的架构。
///
/// 接口来自 XiaoKuService.java:401（飞鸟听书逆向）。
/// 注意：签名有效期约 20 分钟，所以 SourceRouter 的缓存窗口取 18 分钟。
///
/// 本文件只负责「把 rid 变成直链」，不负责选择用哪条链路 ——
/// 那件事（权重 = 可用性、按权重依次降级）在 source.dart 的 SourceRouter 里。
/// 这里的三/四个方法故意保持各自独立：一条挂了不影响其它条的统计与排序。
class KuwoEndpoints {
  KuwoEndpoints(this._http);

  final HttpClient _http;

  static const _carBase =
      'https://mobi.kuwo.cn/mobi.s'
      '?f=web&user=0'
      '&source=kwplayercar_ar_6.0.0.9_B_jiakong_vh.apk'
      '&type=convert_url_with_sign';

  static const _mobileBase =
      'https://mobi.kuwo.cn/mobi.s'
      '?f=web&user=0'
      '&source=kwplayer_ar_10.0.0.0'
      '&type=convert_url_with_sign&br=128kmp3&rid=';

  // 实测 0.2s 量级；3s 没回就是真挂了，别占着降级队列。
  static const _timeout = Duration(seconds: 3);

  /// 链路 1：车机端官方母带签名接口 (XiaoKuService.java 逆向接口)
  /// [br] 决定音质档位：128kmp3 / 192kmp3 / 320kmp3 / 128kaac / 48kaac / flac。
  /// 酷我对同一 rid 的不同 br 会给出不同 CDN 对象（192k 与 320k 常落到同一母带，
  /// flac 与 aac 各自独立），所以它们算互不相同的链路，失败互不牵连。
  Future<String> carSign(String rid, {String br = '128kmp3'}) =>
      _jsonUrl('$_carBase&br=$br&rid=$rid');

  /// 链路 4：通用移动端备用签名口（换一轮 source 指纹）
  Future<String> mobileAlt(String rid) => _jsonUrl('$_mobileBase$rid');

  /// 链路 2/3：酷我防盗链直链接口（返回纯文本直链；format = mp3 / aac）
  Future<String> anti(String rid, String format) async {
    final uri = Uri.parse(
      'http://antiserver.kuwo.cn/anti.s?type=convert_url&format=$format'
      '&rid=$rid&response=url',
    );
    final resp = await (await _http.getUrl(uri)).close().timeout(_timeout);
    if (resp.statusCode != 200) {
      throw SourceException('HTTP ${resp.statusCode}');
    }
    final url = (await resp
            .transform(const Utf8Decoder(allowMalformed: true))
            .join())
        .trim();
    if (url.startsWith('http')) {
      return url;
    }
    throw SourceException('anti 响应异常: $url');
  }

  Future<String> _jsonUrl(String url) async {
    final resp = await (await _http.getUrl(Uri.parse(url)))
        .close()
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw SourceException('HTTP ${resp.statusCode}');
    }
    final body =
        await resp.transform(const Utf8Decoder(allowMalformed: true)).join();
    final j = jsonDecode(body);
    final u = (j is Map && j['data'] is Map) ? j['data']['url'] : null;
    if (u is! String || u.isEmpty) {
      throw const SourceException('接口未返回 url');
    }
    return u;
  }
}
