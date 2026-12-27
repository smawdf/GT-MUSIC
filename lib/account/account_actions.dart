import 'dart:convert';
import 'dart:io';

import 'netease_weapi.dart';

/// 账号侧写操作：把专辑 / 歌手 / 歌单收进网易云账号。
///
/// 实测（2026-11-04）：明文 `POST /api/album/subscribe` 只在移动端 cookie 下可用，
/// PC cookie 要签名；歌手与歌单根本没有明文口。所以统一走 weapi（AES+RSA），
/// 这三个端点在网页版就是这套：
/// - 专辑 `weapi/album/{sub|unsub}`
/// - 歌手 `weapi/artist/{sub|unsub}`
/// - 歌单 `weapi/playlist/{subscribe|unsubscribe}`（要 csrf_token）
class NeteaseAccountActions {
  NeteaseAccountActions({
    HttpClient? client,
    this.timeout = const Duration(seconds: 8),
    NeteaseWeapi? weapi,
  }) : _client = client ?? HttpClient(),
       _weapi = weapi ?? NeteaseWeapi();

  final HttpClient _client;
  final Duration timeout;
  final NeteaseWeapi _weapi;

  static const String _ua =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  /// 收藏 / 取消收藏一张专辑。
  Future<String> albumFavorite({
    required int albumId,
    String? cookie,
    bool subscribe = true,
  }) => _favorite('album', albumId, cookie: cookie, subscribe: subscribe);

  /// 收藏 / 取消收藏一位歌手。
  Future<String> artistFavorite({
    required int artistId,
    String? cookie,
    bool subscribe = true,
  }) => _favorite('artist', artistId, cookie: cookie, subscribe: subscribe);

  /// 收藏 / 取消收藏一张歌单。
  Future<String> playlistFavorite({
    required int playlistId,
    String? cookie,
    bool subscribe = true,
  }) => _favorite('playlist', playlistId, cookie: cookie, subscribe: subscribe);

  Future<String> _favorite(
    String kind,
    int id, {
    String? cookie,
    bool subscribe = true,
  }) async {
    if (id <= 0) return '这条没有能收藏的 id';
    final jar = (cookie ?? '').trim();
    if (jar.isEmpty) return '先在设置 → 账号 登录网易云';
    final csrf = RegExp(r'__csrf=([^;]+)').firstMatch(jar)?.group(1) ?? '';
    final path = switch (kind) {
      'artist' => 'artist/${subscribe ? 'sub' : 'unsub'}',
      'playlist' => 'playlist/${subscribe ? 'subscribe' : 'unsubscribe'}',
      _ => 'album/${subscribe ? 'sub' : 'unsub'}',
    };
    final payload = <String, Object?>{
      'id': id.toString(),
      if (kind == 'playlist') 'csrf_token': csrf,
    };
    return _submit(
      path,
      payload,
      jar,
      ok: subscribe ? '已收藏到网易云账号' : '已从网易云账号取消',
    );
  }

  /// 红心 / 取消红心：把这首歌写回网易云账号。
  ///
  /// 端点 `weapi/radio/like?alg=itembased` 就是网页版点红心走的那一个，
  /// 参数 `{alg, trackId, like, time}`；alg=itembased 让推荐也吃这条反馈，
  /// time=3 是网页端固定值（播放进度占比，与红心本身无关）。
  Future<String> songLike({
    required int trackId,
    String? cookie,
    bool like = true,
  }) async {
    if (trackId <= 0) return '这首歌没有能红心的 id';
    final jar = (cookie ?? '').trim();
    if (jar.isEmpty) return '先在设置 → 账号 登录网易云';
    return _submit(
      'radio/like?alg=itembased',
      <String, Object?>{
        'alg': 'itembased',
        'trackId': trackId.toString(),
        'like': like.toString(),
        'time': '3',
      },
      jar,
      ok: like ? '已红心到网易云账号' : '已取消红心',
    );
  }

  /// 发一次 weapi 写请求并把 JSON code 翻成人话。收藏与红心共用。
  Future<String> _submit(
    String path,
    Map<String, Object?> payload,
    String jar, {
    required String ok,
  }) async {
    final form = _weapi.encrypt(payload);
    try {
      final req = await _client
          .postUrl(Uri.parse('https://music.163.com/weapi/$path'))
          .timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, _ua);
      req.headers.set(HttpHeaders.refererHeader, 'https://music.163.com/');
      req.headers.set(HttpHeaders.cookieHeader, '$jar; os=pc');
      req.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
      req.write(
        'params=${Uri.encodeQueryComponent(form['params']!)}'
        '&encSecKey=${Uri.encodeQueryComponent(form['encSecKey']!)}',
      );
      final resp = await req.close().timeout(timeout);
      final body = await resp.transform(utf8.decoder).join().timeout(timeout);
      Object? raw;
      try {
        raw = jsonDecode(body);
      } catch (_) {
        raw = null;
      }
      final code = raw is Map ? raw['code'] : null;
      if ('$code' == '200') return ok;
      if ('$code' == '-462' || '$code' == '301' || '$code' == '250') {
        return '网易云要求先在客户端绑定手机';
      }
      if ('$code' == '400' || '$code' == '-460') {
        return '网易云没认这个登录态，重新登录试试';
      }
      return '网易云回了 $code';
    } catch (_) {
      return '连不上网易云，稍后再试';
    }
  }
}
