import 'dart:convert';
import 'dart:io';

import 'account/account_platform.dart';
import 'account/account_store.dart';
import 'account/qq_session.dart';
import 'music_platform.dart';
import 'music_quality.dart';
import 'music_qq.dart';
import 'source.dart';

/// QQ 音乐直连：自己换 vkey 拿直链，不借任何别家平台。
///
/// 2026-11 实测（本机真网络）：
///   · `music.pf_song_detail_svr.get_song_detail_yqq` 匿名给得到 `media_mid`
///     （vkey 的 filename 用的是它，不是 songmid —— 用 songmid 拼出来一律
///     `file not exist`）。
///   · `vkey.GetVkeyServer.CgiGetVkey` 匿名只对**免费歌**回 purl；付费/会员歌
///     回 `result:104003`、purl 空串。免费歌也只有 128K（M500）拿得到，
///     M800(320K) / F000(FLAC) 一律 104003。
///   · 所以「什么平台就是什么平台」的诚实边界是：匿名 = 免费歌的 128K；
///     登录（cookie 里有 qqmusic_key + uin）才按会员身份再问一次。
class QqDirectClient {
  QqDirectClient({
    HttpClient? client,
    this.session,
    this.poster,
    Duration? timeout,
  }) : _client = client ?? HttpClient(),
       _ownsClient = client == null,
       timeout = timeout ?? const Duration(seconds: 8);

  final HttpClient _client;
  final bool _ownsClient;
  final Duration timeout;

  /// QQ 登录 cookie 的来源。没给或没登录就按匿名口径（免费歌 128K）。
  final Future<String?> Function()? session;

  /// 只给单测用的 HTTP 替身：给了就不走真网络，直接拿它回包的 JSON。
  final Future<String> Function(Uri uri, String body)? poster;

  String? _cookie;
  DateTime? _cookieAt;

  /// 登录 cookie，60 秒缓存：一次播放可能连着问详情 + vkey + 换档。
  Future<String?> _loginCookie() async {
    final load = session;
    if (load == null) return null;
    final at = _cookieAt;
    if (at != null && DateTime.now().difference(at).inSeconds < 60) {
      return _cookie;
    }
    String? value;
    try {
      value = await load();
    } catch (_) {
      value = null;
    }
    _cookie = value;
    _cookieAt = DateTime.now();
    return value;
  }

  /// 详情：拿 media_mid（vkey 的 filename 靠它拼）。
  Future<QqTrackFile?> trackFile(String mid) async {
    final body = jsonEncode(<String, Object?>{
      'comm': <String, Object?>{
        'uin': '0',
        'format': 'json',
        'ct': 24,
        'cv': 0,
      },
      'req_0': <String, Object?>{
        'module': 'music.pf_song_detail_svr',
        'method': 'get_song_detail_yqq',
        'param': <String, Object?>{'song_type': 0, 'song_mid': mid},
      },
    });
    return parseQqTrackFile(await _post(body));
  }

  /// vkey 换链：拿到了就是能直接播的地址，空串（purl 为空）就是这首要会员。
  Future<String?> vkeyUrl(String mid, String fileName) async {
    final cookie = await _loginCookie();
    final s = QqSession.fromCookie(cookie);
    final uin = s?.uin ?? '0';
    final body = jsonEncode(<String, Object?>{
      'comm': <String, Object?>{
        'uin': uin,
        'format': 'json',
        'ct': 24,
        'cv': s == null ? 0 : 10101,
        if (s != null) 'authst': s.skey,
      },
      'req_0': <String, Object?>{
        'module': 'vkey.GetVkeyServer',
        'method': 'CgiGetVkey',
        'param': <String, Object?>{
          'guid': '10000',
          'songmid': <String>[mid],
          'songtype': <int>[0],
          'uin': uin,
          'loginflag': 1,
          'platform': '20',
          'filename': <String>[fileName],
        },
      },
    });
    return parseQqVkeyUrl(await _post(body));
  }

  /// rid → 直链。档位沿 [MusicQuality.ladderFor] 往下退；全退完还是空 purl，
  /// 就如实抛「要会员」，不拿别的平台顶。
  Future<SourceLink> link(
    String rid, {
    MusicQuality quality = MusicQuality.k128,
    bool exact = false,
  }) async {
    final track = qqTrackOf(rid);
    if (track == null) {
      throw SourceException('不是 QQ 曲目标识：$rid', kind: SourceErrorKind.parse);
    }
    final file = await trackFile(track.mid);
    final media = file?.mediaMid ?? '';
    if (media.isEmpty) {
      throw SourceException(
        'QQ 详情没给 media_mid（mid=${track.mid}）',
        kind: SourceErrorKind.parse,
      );
    }
    Object? last;
    for (final level in MusicQuality.ladderFor(
      MusicPlatform.qq,
      quality,
      exact: exact,
      // 内置 QQ 官方 vkey 直连匿名只到 128K；320K/无损要会员。HQ/Hi-Res/母带
      // 这类档它连文件名都拼不出来，直接按三档收窄，不空跑。
      capability: const <MusicQuality>[
        MusicQuality.k128,
        MusicQuality.k320,
        MusicQuality.flac,
      ],
    )) {
      final name = qqFileNameFor(level, media);
      final url = await vkeyUrl(track.mid, name);
      if (url == null) {
        last = SourceException(
          'QQ 只给免费歌的 128K，这首要会员',
          kind: SourceErrorKind.copyright,
        );
        continue;
      }
      return SourceLink(url, quality: level);
    }
    throw last is SourceException
        ? last
        : SourceException('QQ 没给直链', kind: SourceErrorKind.copyright);
  }

  Future<String> _post(String body) async {
    final fake = poster;
    if (fake != null) {
      return fake(Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg'), body);
    }
    final req = await _client
        .postUrl(Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg'))
        .timeout(timeout);
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    req.headers.set(HttpHeaders.refererHeader, 'https://y.qq.com/');
    req.headers.contentType = ContentType.json;
    req.write(body);
    final resp = await req.close().timeout(timeout);
    final text = await resp
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(timeout);
    if (resp.statusCode != HttpStatus.ok) {
      throw SourceException(
        'QQ 详情 HTTP ${resp.statusCode}',
        kind: SourceErrorKind.network,
      );
    }
    return text;
  }

  void close() {
    if (_ownsClient) _client.close(force: true);
  }
}

const String _ua =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0 Safari/537.36';

/// QQ 曲目文件信息：vkey 要 [mediaMid]，[sizes] 只是给人看的「官方有没有这一档」。
class QqTrackFile {
  const QqTrackFile({
    required this.mid,
    required this.mediaMid,
    this.name = '',
    this.sizes = const <String, int>{},
  });

  final String mid;
  final String mediaMid;
  final String name;

  /// 键是档位 id（128k / 320k / flac），值是源站报的字节数（拿不到就不记）。
  final Map<String, int> sizes;
}

/// `get_song_detail_yqq` 的回包 → [QqTrackFile]；认不出返回 null。
QqTrackFile? parseQqTrackFile(String body) {
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } catch (_) {
    return null;
  }
  final track = _map(
    _map(_map(_map(decoded)?['req_0'])?['data'])?['track_info'],
  );
  if (track == null) return null;
  final file = _map(track['file']);
  if (file == null) return null;
  final mid = _str(track['mid']);
  final media = _str(file['media_mid']);
  if (mid.isEmpty || media.isEmpty) return null;
  final sizes = <String, int>{};
  void take(String tier, String key) {
    final n = _int(file[key]);
    if (n > 0) sizes[tier] = n;
  }

  take('128k', 'size_128mp3');
  take('320k', 'size_320mp3');
  take('flac', 'size_flac');
  return QqTrackFile(
    mid: mid,
    mediaMid: media,
    name: _str(track['name']),
    sizes: sizes,
  );
}

/// 档位 → vkey 的 filename 前缀。
///
/// M500=128K mp3、M800=320K mp3、F000=FLAC（2026-11 实测：免费歌只认 M500）。
String qqFileNameFor(MusicQuality quality, String mediaMid) {
  final prefix = switch (quality) {
    MusicQuality.k320 => 'M800',
    MusicQuality.flac ||
    MusicQuality.flac24bit ||
    MusicQuality.hires ||
    MusicQuality.master ||
    MusicQuality.atmos => 'F000',
    MusicQuality.k128 => 'M500',
  };
  final ext = prefix == 'F000' ? 'flac' : 'mp3';
  return '$prefix$mediaMid.$ext';
}

/// vkey 回包 → 可播地址（sip + purl）；purl 为空返回 null（= 这首要会员）。
String? parseQqVkeyUrl(String body) {
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } catch (_) {
    return null;
  }
  final data = _map(_map(_map(decoded)?['req_0'])?['data']);
  if (data == null) return null;
  final infos = _list(data['midurlinfo']);
  if (infos.isEmpty) return null;
  final purl = _str(_map(infos.first)?['purl']);
  if (purl.isEmpty) return null;
  final sips = _list(data['sip']);
  final sip = sips.isEmpty
      ? 'https://dl.stream.qqmusic.qq.com/'
      : _str(sips.first);
  final base = sip.isEmpty ? 'https://dl.stream.qqmusic.qq.com/' : sip;
  return '$base$purl';
}

/// vkey 回包里的 result 码（104003 = 要会员/要付费，排障与单测用）。
int parseQqVkeyResult(String body) {
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } catch (_) {
    return -1;
  }
  final data = _map(_map(_map(decoded)?['req_0'])?['data']);
  final infos = _list(data?['midurlinfo']);
  if (infos.isEmpty) return -1;
  return _int(_map(infos.first)?['result']);
}

/// 本机账号里的 QQ 登录 cookie（设置 → 账号）。没登录就是 null。
Future<String?> qqCookieFromStore() async {
  try {
    final book = await const AccountStore().load();
    return book.cookieOf(AccountPlatform.qq);
  } catch (_) {
    return null;
  }
}

/// 一条播放链路：QQ 直连。
SourceSpec qqDirectSpec({QqDirectClient? client}) {
  final c = client ?? QqDirectClient(session: qqCookieFromStore);
  return SourceSpec(
    id: 'qq-direct',
    platform: 'QQ音乐',
    name: 'QQ 直连',
    desc: '官方 vkey 换链：匿名只给免费歌的 128K，登录后按会员档',
    seed: 60,
    accepts: (rid) => rid.startsWith('qq:'),
    fetch: (rid) => c.link(rid, quality: MusicQuality.k128).then((l) => l.url),
    fetchQuality: (rid, quality) => c.link(rid, quality: quality),
    fetchExact: (rid, quality) => c.link(rid, quality: quality, exact: true),
  );
}

Map<String, Object?>? _map(Object? v) {
  if (v is Map<String, Object?>) return v;
  if (v is Map) return v.map((k, val) => MapEntry(k.toString(), val));
  return null;
}

List<Object?> _list(Object? v) => v is List ? v : const <Object?>[];

String _str(Object? v) => v == null ? '' : v.toString().trim();

int _int(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(_str(v)) ?? 0;
}
