import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:crypto/crypto.dart';

import 'audio_cache.dart' show CacheUsage;
import 'lyric_ttml.dart';
import 'music_lyrics.dart';
import 'music_netease.dart';
import 'music_qq.dart';

/// 这一状态是「这家没收录」（返回 null），还是「这次没连上」（抛出）。
///
/// 404 / 204 是站方明确说「没有」，按没收录处理；5xx、超时、socket 错误是
/// 网络故障，必须抛出去让 findLyrics 记下 failed=true —— 否则一次抖动会被
/// 写进 _cache，之后每次进歌词页都直接说「暂无歌词」，再也不重试。
@visibleForTesting
bool isLyricMissingStatus(int status) =>
    status == HttpStatus.notFound || status == HttpStatus.noContent;

/// 一首歌取词的线索：问别人家要「歌名 + 歌手 + 时长」这三样。
///
/// 时长不是摆设：同名的口水歌、翻唱、live 版满地都是，只有时长能把它筛掉。
/// [neteaseId] 有值就先问网易云（我们本来就知道 id），拿不到再按线索问别人。
class LyricQuery {
  const LyricQuery({
    required this.title,
    this.artist,
    this.album,
    this.duration,
    this.neteaseId,
  });

  final String title;
  final String? artist;
  final String? album;
  final Duration? duration;
  final int? neteaseId;

  /// 缓存键：同一首歌重复进歌词页不该再打一遍网络。
  String get key {
    final t = title.trim().toLowerCase();
    final a = (artist ?? '').trim().toLowerCase();
    // 带上 neteaseId：只靠 id 取词（没有歌名）时，两条不同的歌否则会撞成一条。
    return '$t|$a|${duration?.inSeconds ?? 0}|${neteaseId ?? ''}';
  }

  bool get hasCjk => _cjk.hasMatch('$title ${artist ?? ''}');

  /// 汉字判据。带上 Ext-A 与兼容区：歌词标题里偶尔有「㐀」「豈」这类字。
  static final RegExp _cjk = RegExp(
    r'[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]',
  );
}

/// 取词结果 + 是谁给的。界面只认 [lrc]，但出错时要知道该怪谁，
/// 测试也要能断言「到底走了哪条链」。
class LyricsFound {
  const LyricsFound(this.lrc, this.source, {this.failed = false});

  static const LyricsFound none = LyricsFound(Lrc.empty, '');

  final Lrc lrc;

  /// netease / lrclib / kugou / 空串（没找到）。
  final String source;

  /// 空结果还要分两种：一家都没连上（该说「没取到，重试」），还是都查通了
  /// 但确实没收录（该说「暂无歌词」）。混成一句就是在骗人。
  final bool failed;

  bool get isEmpty => lrc.isEmpty;
}

/// 一家歌词站的抽象。返回 null 表示「这家没有」，抛异常表示「这次没连上」——
/// 两者都要能区分，否则连不上会被当成「没收录」。
abstract class LyricFetcher {
  String get name;

  Future<Lrc?> fetch(LyricQuery q);
}

/// lrclib.net：开放歌词库，按 track_name + artist_name + duration 精确查。
///
/// 只收带时间轴的歌词（syncedLyrics）；它也有 plainLyrics（无时间的纯文本），
/// 但把没有时间的词按整段铺上去就是伪造同步，宁可空着。
///
/// 已知短板：部分中文词条是繁体（用户投稿，没人管简繁），所以中文歌默认先问
/// 酷狗、后问这里。
class LrclibFetcher implements LyricFetcher {
  LrclibFetcher({
    Uri? base,
    HttpClient? client,
    this.timeout = const Duration(seconds: 8),
  }) : _base = base ?? Uri.parse('https://lrclib.net'),
       _client = client ?? HttpClient();

  final Uri _base;
  final HttpClient _client;
  final Duration timeout;

  @override
  String get name => 'lrclib';

  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    final exact = await _get(q);
    if (exact != null) return exact;
    return _search(q);
  }

  /// 精确查要时长对得上（服务端差 2 秒就 404），所以只报我们手里这一个值。
  Future<Lrc?> _get(LyricQuery q) async {
    final params = <String, String>{
      'track_name': q.title,
      if ((q.artist ?? '').isNotEmpty) 'artist_name': q.artist!,
      if ((q.album ?? '').isNotEmpty) 'album_name': q.album!,
    };
    final dur = q.duration;
    if (dur != null && dur.inSeconds > 5) {
      params['duration'] = '${dur.inSeconds}';
    }
    final node = await _json(
      _base.replace(path: '/api/get', queryParameters: params),
    );
    return _fromNode(node);
  }

  Future<Lrc?> _search(LyricQuery q) async {
    final params = <String, String>{'track_name': q.title};
    if ((q.artist ?? '').isNotEmpty) params['artist_name'] = q.artist!;
    final node = await _json(
      _base.replace(path: '/api/search', queryParameters: params),
    );
    if (node is! List) return null;

    Lrc? best;
    var bestScore = double.infinity;
    for (final raw in node) {
      final lrc = _fromNode(raw);
      if (lrc == null) continue;
      final item = raw as Map;
      final dur = (item['duration'] as num?)?.toDouble();
      // 时长差就是同曲异版唯一的指纹：差 3 秒内才算同一版。
      final gap = (dur == null || q.duration == null)
          ? 3.0
          : (dur - q.duration!.inMilliseconds / 1000).abs();
      if (gap > 3) continue;
      final sameTitle =
          '${item['trackName'] ?? ''}'.trim().toLowerCase() ==
          q.title.trim().toLowerCase();
      final score = gap + (sameTitle ? 0 : 5);
      if (score < bestScore) {
        bestScore = score;
        best = lrc;
      }
    }
    return best;
  }

  Lrc? _fromNode(Object? node) {
    if (node is! Map) return null;
    if (node['instrumental'] == true) return null; // 纯音乐占位句不如空态
    final synced = '${node['syncedLyrics'] ?? ''}'.trim();
    if (synced.isEmpty) return null;
    final lrc = LyricParser.normalize(LyricParser.parse(synced));
    return lrc.isEmpty ? null : lrc;
  }

  Future<Object?> _json(Uri uri) async {
    final req = await _client.getUrl(uri).timeout(timeout);
    req.headers.set(HttpHeaders.userAgentHeader, 'GTListen/1.0 lyric');
    final resp = await req.close().timeout(timeout);
    final text = await resp
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(timeout);
    // 404 / 204 = 没收录；其余非 2xx（尤其 5xx）与网络异常一律抛出。
    if (isLyricMissingStatus(resp.statusCode)) return null;
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException('HTTP ${resp.statusCode}', uri: uri);
    }
    try {
      return jsonDecode(text);
    } on FormatException {
      // 站方回的并不是 JSON（改版 / 风控页）：当这家没收录。
      return null;
    }
  }
}

/// KRC 的密钥与解密（krc1 头 + zlib 解压 + 16 字节 XOR），与 vendored
/// kugou_api 的 decryptKrc 同算法。
const List<int> _krcKey = <int>[
  0x40,
  0x47,
  0x61,
  0x77,
  0x5e,
  0x32,
  0x74,
  0x47,
  0x51,
  0x36,
  0x31,
  0x2d,
  0xce,
  0xd2,
  0x6e,
  0x69,
];

/// 解酷狗 krc1：`krc1` 头 + XOR(zlib(utf8 KRC), 16 字节密钥)。
///
/// 顺序不能反：先 XOR 再解压。之前反着来（先 zlib.decode 再 XOR）第一字节就
/// 不是合法的 zlib 头，整首 KRC 直接解失败、被迫退回行级 LRC，逐字全丢。
/// 公开给单测喂一份真的 `krc1 + XOR(zlib(...))` 字节。
@visibleForTesting
String decryptKrcBytes(List<int> data) {
  if (data.length < 4) return '';
  if (String.fromCharCodes(data.sublist(0, 4)) != 'krc1') return '';
  final xored = List<int>.generate(
    data.length - 4,
    (i) => data[i + 4] ^ _krcKey[i % _krcKey.length],
  );
  final decompressed = zlib.decode(xored);
  return utf8.decode(decompressed, allowMalformed: true);
}

/// 酷狗歌词站：先 search 出候选（带 id + accesskey + 时长），再 download 取 LRC。
///
/// fmt=lrc 讨来的是 **base64 编码的明文 LRC**，不是 KRC —— 官方 KRC 要 16 字节
/// XOR + zlib 解密，走明文这条路就绕开了整个密钥问题。
///
/// 候选质量参差（投稿的人会把歌手名写成歌名），所以先挑「官方推荐歌词」，
/// 再按时长筛掉异版。
class KugouFetcher implements LyricFetcher {
  KugouFetcher({
    Uri? base,
    HttpClient? client,
    this.timeout = const Duration(seconds: 8),
  }) : _base = base ?? Uri.parse('https://lyrics.kugou.com'),
       _client = client ?? HttpClient();

  final Uri _base;
  final HttpClient _client;
  final Duration timeout;

  @override
  String get name => 'kugou';

  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    // 「歌名 歌手」命中更准，但库里脏数据多，退一步只用歌名再试一次。
    final keywords = <String>[
      if ((q.artist ?? '').isNotEmpty) '${q.title} ${q.artist}'.trim(),
      q.title.trim(),
    ];
    for (final kw in keywords) {
      if (kw.isEmpty) continue;
      final candidates = await _search(kw);
      final pick = _pick(candidates, q);
      if (pick == null) continue;
      final lrc = await _download(pick);
      if (lrc != null) return lrc;
    }
    return null;
  }

  Future<List<Map>> _search(String keyword) async {
    final uri = _base.replace(
      path: '/search',
      queryParameters: {
        'ver': '1',
        'man': 'yes',
        'client': 'pc',
        'keyword': keyword,
      },
    );
    final node = await _json(uri);
    if (node is! Map) return const [];
    final list = node['candidates'];
    if (list is! List) return const [];
    return [
      for (final c in list)
        if (c is Map) c,
    ];
  }

  /// 按酷狗音轨 `hash` 精确查询酷狗官方歌词（优先 KRC 逐字，回退 LRC）。
  ///
  /// 酷狗曲目本来就带音频指纹 hash：直接传 `hash=` 命中率与同步精度远高于
  /// 靠「歌名+歌手」模糊搜，避免撞到 Live / 翻唱 / DJ 异版。
  Future<Lrc?> fetchByHash(
    String hash, {
    Duration? duration,
    String title = '',
    String artist = '',
  }) async {
    final h = hash.trim();
    if (h.isEmpty) return null;
    final params = <String, String>{
      'ver': '1',
      'man': 'yes',
      'client': 'pc',
      'hash': h,
      if (duration != null && duration > Duration.zero)
        'duration': '${duration.inMilliseconds}',
    };
    final uri = _base.replace(path: '/search', queryParameters: params);
    final node = await _json(uri);
    if (node is! Map) return null;
    final list = node['candidates'];
    if (list is! List || list.isEmpty) return null;
    final candidates = <Map>[
      for (final c in list)
        if (c is Map) c,
    ];
    final q = LyricQuery(title: title, artist: artist, duration: duration);
    final pick = _pick(candidates, q) ?? candidates.first;
    return _download(pick);
  }

  Map? _pick(List<Map> candidates, LyricQuery q) {
    final wantTitle = LunabeatFetcher._norm(q.title);
    final wantArtist = LunabeatFetcher._norm(q.artist ?? '');
    Map? best;
    var bestScore = double.infinity;
    for (final c in candidates) {
      final ms = (c['duration'] as num?)?.toDouble();
      final gap = (ms == null || q.duration == null)
          ? 2.0
          : (ms / 1000 - q.duration!.inMilliseconds / 1000).abs();
      // 严控时长差在 3.5 秒内：差 4–5 秒往往已经是异版前奏或裁剪版，整首错位 1–2 句。
      if (gap > 3.5) continue;
      final official = '${c['product_from'] ?? ''}'.contains('官方');
      // 官方加权收敛到 0.8s：只有时长同样贴近时才优先官方，不让差 3 秒的异版压过准版。
      var score = gap + (official ? 0.0 : 0.8);
      final song = LunabeatFetcher._norm('${c['song'] ?? ''}');
      if (wantTitle.isNotEmpty && song.isNotEmpty) {
        if (song == wantTitle) {
          score -= 0.6;
        } else if (!song.contains(wantTitle) && !wantTitle.contains(song)) {
          score += 4.0;
        }
      }
      final singer = LunabeatFetcher._norm('${c['singer'] ?? ''}');
      if (wantArtist.isNotEmpty && singer.isNotEmpty) {
        if (singer.contains(wantArtist) || wantArtist.contains(singer)) {
          score -= 0.4;
        } else {
          score += 1.5;
        }
      }
      if (score < bestScore) {
        bestScore = score;
        best = c;
      }
    }
    return best;
  }

  Future<Lrc?> _download(Map candidate) async {
    // 先试 KRC（逐字），解不出来再退回 base64 明文 LRC。
    final krcRaw = await _content(candidate, 'krc');
    if (krcRaw != null) {
      try {
        final text = decryptKrcBytes(base64Decode(krcRaw));
        if (text.isNotEmpty) {
          final lrc = LyricParser.normalize(LyricParser.parseKrc(text));
          if (lrc.isNotEmpty) return lrc;
        }
      } catch (_) {
        // KRC 加密/改版：走下面的 LRC。
      }
    }
    final lrcRaw = await _content(candidate, 'lrc');
    if (lrcRaw == null) return null;
    try {
      final text = utf8.decode(base64Decode(lrcRaw));
      final lrc = LyricParser.normalize(LyricParser.parse(text));
      return lrc.isEmpty ? null : lrc;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _content(Map candidate, String fmt) async {
    final id = '${candidate['id'] ?? ''}';
    final key = '${candidate['accesskey'] ?? ''}';
    if (id.isEmpty || key.isEmpty) return null;
    final uri = _base.replace(
      path: '/download',
      queryParameters: {
        'ver': '1',
        'client': 'pc',
        'id': id,
        'accesskey': key,
        'fmt': fmt,
        'charset': 'utf8',
      },
    );
    final node = await _json(uri);
    if (node is! Map) return null;
    final encoded = '${node['content'] ?? ''}'.trim();
    return encoded.isEmpty ? null : encoded;
  }

  Future<Object?> _json(Uri uri) async {
    final req = await _client.getUrl(uri).timeout(timeout);
    req.headers.set(HttpHeaders.userAgentHeader, 'GTListen/1.0 lyric');
    final resp = await req.close().timeout(timeout);
    final text = await resp
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(timeout);
    if (isLyricMissingStatus(resp.statusCode)) return null;
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException('HTTP ${resp.statusCode}', uri: uri);
    }
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }
}

/// 取纯文本的最小网络面。抽出来是为了单测能塞一份固定 JSON，不用起 HTTP 服务。
abstract class TextTransport {
  Future<String?> getText(Uri uri);
}

/// 默认实现：一次 GET、硬超时、失败返回 null（拿不到就保持原歌词，不炸界面）。
class HttpTextTransport implements TextTransport {
  HttpTextTransport({
    HttpClient? client,
    this.timeout = const Duration(seconds: 10),
  }) : _client = client ?? HttpClient();

  final HttpClient _client;
  final Duration timeout;

  @override
  Future<String?> getText(Uri uri) async {
    final req = await _client.getUrl(uri).timeout(timeout);
    req.headers.set(HttpHeaders.userAgentHeader, 'GTListen/1.0 lyric');
    final resp = await req.close().timeout(timeout);
    final body = await resp
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(timeout);
    // 404 / 204 是真「没这个文件」；5xx 与超时是没连上，必须抛出去。
    if (isLyricMissingStatus(resp.statusCode)) return null;
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException('HTTP ${resp.statusCode}', uri: uri);
    }
    return body;
  }
}

/// Lunabeat 的 ttml-hub：一份托管在 GitHub Pages 上的 TTML 逐字歌词库。
///
/// 为什么加它：酷狗 / lrclib / 网易云给的多是**行级** LRC，逐字只到「词」这一层
/// 还得靠 yrc（只有网易云有 id 时才拿得到）。ttml-hub 里是 TTML，每个字都有
/// begin/end，正好补上「没有网易云 id 的歌一屏大字齐亮」这个短板。
///
/// 取词两步：先拉 api/v1/songs.json（1.6MB 索引，按标题/歌手本地打分挑一条），
/// 再按条目里的 path 拉 .ttml。索引进程内缓存，默认 6 小时过期。
class LunabeatFetcher implements LyricFetcher {
  LunabeatFetcher({
    Uri? base,
    TextTransport? transport,
    this.ttl = const Duration(hours: 6),
  }) : _root = _trim(base ?? Uri.parse(defaultRoot)),
       _transport = transport ?? HttpTextTransport();

  /// 官方 ttml-hub 根地址。
  static const String defaultRoot = 'https://2755337087.github.io/ttml-hub';

  final Uri _root;
  final TextTransport _transport;

  /// 索引缓存有效期。
  final Duration ttl;

  @override
  String get name => 'lunabeat';

  Uri get _catalogUri => Uri.parse('$_root/api/v1/songs.json');

  Uri _lyricsUri(String path) => Uri.parse('$_root/$path');

  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    final songs = await _catalog();
    if (songs == null || songs.isEmpty) return null;
    final pick = pickSong(songs, q);
    if (pick == null) return null;
    final path = (pick['path'] ?? '').toString();
    if (path.isEmpty) return null;
    final raw = await _transport.getText(_lyricsUri(path));
    if (raw == null || raw.isEmpty) return null;
    final lrc = LyricParser.normalize(LyricTtml.parse(raw));
    return lrc.isEmpty ? null : lrc;
  }

  /// 索引：拉一次、缓存住；网络挂了就退回旧缓存（有总比没有强）。
  Future<List<Map>?> _catalog() async {
    final now = DateTime.now();
    final cached = _catalogCache[_root];
    if (cached != null && now.difference(cached.at) < ttl) return cached.songs;
    // 并发单飞：同一 root 的多个 fetch 共用一次 1.6MB 下载。
    final key = _root.toString();
    final inFlight = _lunabeatInFlight[key];
    if (inFlight != null) return inFlight;
    final future = _fetchCatalog(cached);
    _lunabeatInFlight[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_lunabeatInFlight[key], future)) {
        _lunabeatInFlight.remove(key);
      }
    }
  }

  Future<List<Map>?> _fetchCatalog(_Catalog? cached) async {
    final now = DateTime.now();
    final raw = await _transport.getText(_catalogUri);
    if (raw == null || raw.isEmpty) return cached?.songs;
    try {
      final node = jsonDecode(raw);
      if (node is! Map) return cached?.songs;
      final list = node['songs'];
      if (list is! List) return cached?.songs;
      final songs = <Map>[
        for (final s in list)
          if (s is Map) s,
      ];
      if (songs.isEmpty) return cached?.songs;
      _catalogCache[_root] = _Catalog(at: now, songs: songs);
      return songs;
    } catch (_) {
      return cached?.songs;
    }
  }

  /// 在索引里挑一条最像的。纯函数，单测直接喂内存里的 JSON。
  ///
  /// 索引里没有时长，所以「同一版」只能靠标题 + 歌手判断：标题归一化后完全
  /// 相同最好，前缀 / 包含次之；歌手对得上再减一档。
  ///
  /// **部分命中必须歌手也沾边，否则直接丢**。理由是实测出来的：查
  /// 「万里长城永不倒」（叶振棠，霍元甲主题曲）时，索引里唯一的候选是
  /// GAI《万里长城》（专辑《光宗耀祖》）——标题正好是前缀、歌手完全两个人，
  /// 正文是另一首歌（只在副歌借用了两句），但它带逐字时间轴、跑得比酷狗快，
  /// 于是抢在正确行级之前上屏。整屏词都是别人的，比空态严重得多。
  ///
  /// 完全同名时不看歌手：索引里常常只有原唱，我们手里可能是翻唱，
  /// 这种「同名翻唱」本来就该收。
  static Map? pickSong(List<Map> songs, LyricQuery q) {
    final want = _norm(q.title);
    if (want.isEmpty) return null;
    final artist = _norm(q.artist ?? '');
    Map? best;
    var bestScore = 1 << 30;
    for (final s in songs) {
      final title = _norm((s['title'] ?? '').toString());
      if (title.isEmpty) continue;
      final exact = title == want;
      int score;
      if (exact) {
        score = 0;
      } else if (title.startsWith(want) || want.startsWith(title)) {
        score = 2;
      } else if (title.contains(want)) {
        score = 4;
      } else {
        continue;
      }
      final artists = <String>[
        for (final a in (s['artists'] as List? ?? const <Object?>[]))
          _norm(a.toString()),
      ];
      final sameArtist =
          artist.isNotEmpty &&
          artists.any(
            (a) => a.isNotEmpty && (a.contains(artist) || artist.contains(a)),
          );
      // 标题只对上一半 → 歌手是唯一还能证明「同一首歌」的东西。
      if (!exact && !sameArtist) continue;
      if (artist.isNotEmpty) score += sameArtist ? -1 : 6;
      if (score < bestScore) {
        bestScore = score;
        best = s;
      }
    }
    return best;
  }

  /// 归一化：小写、去空白、去中英文标点（索引里有「《歌名》(影视版)」这类写法）。
  ///
  /// 顿号「、」必须在表里：抬头判断拿它做「歌手也对得上吗」的判据（见
  /// [stripLyricMeta]），而酷狗/网易云的多人写法是「香港中乐团、叶振棠」，
  /// 实际抬头写的是「万里长城永不倒 (Live) - 香港中乐团/叶振棠」。少了这个
  /// 顿号，两边的歌手串永远对不上，0 秒那一行抬头就留在时间轴里 ——
  /// 一进歌词页，还没开唱就先亮着一行「歌名 - 歌手」。
  static String _norm(String s) {
    final lowered = s.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    final buf = StringBuffer();
    for (final ch in lowered.split('')) {
      if (!_noise.contains(ch)) buf.write(ch);
    }
    return buf.toString();
  }

  static const String _noise =
      '《》()（）[]【】{}<>·・“”"‘’\'\',，、.。!！?？:：;；-—_~&|/\\+';

  static Uri _trim(Uri u) =>
      Uri.parse(u.toString().replaceAll(RegExp(r'/+$'), ''));
}

class _Catalog {
  const _Catalog({required this.at, required this.songs});

  final DateTime at;
  final List<Map> songs;
}

final Map<Uri, _Catalog> _catalogCache = <Uri, _Catalog>{};
final Map<String, Future<List<Map>?>> _lunabeatInFlight =
    <String, Future<List<Map>?>>{};

/// 测试用：清掉 ttml-hub 索引缓存，避免用例之间互相污染。
void clearLunabeatCatalogCache() {
  _catalogCache.clear();
  _lunabeatInFlight.clear();
}

/// QQ 音乐官方歌词站（用于非 QQ 平台的兜底）：先走匿名曲目检索按歌名/歌手/时长
/// 精准挑出 `songmid`，再调 `QqMusicClient.lyric(mid)` 取官方 LRC（含译文与罗马音）。
class QqFetcher implements LyricFetcher {
  QqFetcher({
    Uri? searchBase,
    HttpClient? client,
    this.lyricLoader,
    this.timeout = const Duration(seconds: 6),
  }) : _searchBase =
           searchBase ??
           Uri.parse('https://shc.y.qq.com/soso/fcgi-bin/search_for_qq_cp'),
       _client = client ?? HttpClient();

  final Uri _searchBase;
  final HttpClient _client;
  final Future<Lrc> Function(String mid)? lyricLoader;
  final Duration timeout;

  @override
  String get name => 'qq';

  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    final kw = [
      q.title.trim(),
      if ((q.artist ?? '').trim().isNotEmpty) q.artist!.trim(),
    ].where((s) => s.isNotEmpty).join(' ');
    if (kw.isEmpty) return null;

    final uri = _searchBase.replace(
      queryParameters: <String, String>{
        'w': kw,
        'n': '8',
        'p': '1',
        'format': 'json',
      },
    );
    final req = await _client.getUrl(uri).timeout(timeout);
    req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
    req.headers.set(HttpHeaders.refererHeader, 'https://y.qq.com/');
    final resp = await req.close().timeout(timeout);
    final body = await resp
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(timeout);
    if (isLyricMissingStatus(resp.statusCode)) return null;
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException('HTTP ${resp.statusCode}', uri: uri);
    }
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return null;
    }
    final data = decoded is Map ? decoded['data'] : null;
    final song = data is Map ? data['song'] : null;
    final list = song is Map ? song['list'] : null;
    if (list is! List || list.isEmpty) return null;

    final mid = _pickMid(list, q);
    if (mid == null || mid.isEmpty) return null;

    final Lrc lrc;
    final loader = lyricLoader;
    if (loader != null) {
      lrc = await loader(mid);
    } else {
      final qq = QqMusicClient(timeout: timeout);
      try {
        lrc = await qq.lyric(mid);
      } finally {
        qq.close();
      }
    }
    final norm = LyricParser.normalize(lrc);
    return norm.isEmpty ? null : norm;
  }

  static String? _pickMid(List<Object?> list, LyricQuery q) {
    final wantTitle = LunabeatFetcher._norm(q.title);
    final wantArtist = LunabeatFetcher._norm(q.artist ?? '');
    String? bestMid;
    var bestScore = double.infinity;

    for (final raw in list) {
      if (raw is! Map) continue;
      final mid = '${raw['songmid'] ?? ''}'.trim();
      final name = LunabeatFetcher._norm('${raw['songname'] ?? ''}');
      if (mid.isEmpty || name.isEmpty) continue;

      final interval = (raw['interval'] as num?)?.toDouble();
      final gap = (interval == null || interval <= 0 || q.duration == null)
          ? 1.5
          : (interval - q.duration!.inMilliseconds / 1000).abs();
      if (gap > 3.5) continue;

      final titleExact = name == wantTitle;
      final titleMatch =
          titleExact || name.contains(wantTitle) || wantTitle.contains(name);
      if (!titleMatch) continue;

      final singers = <String>[
        for (final s in (raw['singer'] as List? ?? const <Object?>[]))
          if (s is Map) LunabeatFetcher._norm('${s['name'] ?? ''}'),
      ];
      final artistMatch =
          wantArtist.isNotEmpty &&
          singers.any(
            (a) =>
                a.isNotEmpty &&
                (a.contains(wantArtist) || wantArtist.contains(a)),
          );
      if (!titleExact && wantArtist.isNotEmpty && !artistMatch) continue;

      var score = gap;
      if (!titleExact) score += 2.0;
      if (wantArtist.isNotEmpty) score += artistMatch ? -0.8 : 2.5;
      if (score < bestScore) {
        bestScore = score;
        bestMid = mid;
      }
    }
    return bestMid;
  }
}

/// 默认链：中文歌先问 QQ 与酷狗（官方库大、简体、按时长精准筛），拉丁歌先问 lrclib。
List<LyricFetcher> defaultLyricChain(LyricQuery q) {
  final cached = _chainCache[q.hasCjk];
  if (cached != null) return cached;
  // 每家 5 秒超时：findLyrics 现在是「第一家 + 最快一家」的最坏路径，
  // 超时压短一点，整体最多 ~10 秒，不再像以前串行 3×8–10 秒那么久。
  const t = Duration(seconds: 5);
  final chain = q.hasCjk
      ? <LyricFetcher>[
          QqFetcher(timeout: t),
          KugouFetcher(timeout: t),
          LunabeatFetcher(),
          LrclibFetcher(timeout: t),
        ]
      : <LyricFetcher>[
          LrclibFetcher(timeout: t),
          QqFetcher(timeout: t),
          KugouFetcher(timeout: t),
          LunabeatFetcher(),
        ];
  return _chainCache[q.hasCjk] = chain;
}

final Map<bool, List<LyricFetcher>> _chainCache = <bool, List<LyricFetcher>>{};

const int _cacheLimit = 128;
final Map<String, LyricsFound> _cache = <String, LyricsFound>{};

/// 直连口（QQ 的歌词口 + 译文贴片）拿到的词。
///
/// 这条路不走 [findLyrics]，那份缓存里没有它；不另存一份的话，QQ 歌第二次进
/// 歌词页仍要重新联网，屏上就会先闪一帧「正在取歌词…」。进程内有效、不落盘。
final Map<String, LyricsFound> _directCache = <String, LyricsFound>{};

/// 歌词缓存**升级**广播：行级先上屏、逐字（TTML / yrc）后来才到时，[_upgradeCache]
/// 会把新词写进内存缓存，并在这里发出那条缓存键（[LyricQuery.key]）。
///
/// 为什么需要它：歌词页早已拿着行级那份词在唱，后台悄悄升到逐字后，如果界面
/// 不重读缓存，用户这一整首看到的还是行级扫光 —— 「下次进歌词页才是逐字」。
/// [ActiveLyricController] 监听这条流，命中当前曲的键就无感换词（同一份 LRC、
/// 同一份繁简、同一份偏移，切行不闪）。
///
/// 广播流：可以有多个监听者（歌词页 + 播放条），且**永不关闭**（进程级单例）。
final StreamController<String> _upgradeEvents =
    StreamController<String>.broadcast();

/// 歌词缓存升级事件流，事件是 [LyricQuery.key]。
Stream<String> get lyricCacheUpgrades => _upgradeEvents.stream;

/// 同步内存缓存查询：命中即「这首词已经在本进程里」。
///
/// 界面层（`LyricsPane._load`）拿它来跳过 `_Phase.loading`：同一首第二次进歌词页
/// 直接就是 ready，一帧等待文案都不摆。只看内存、不看磁盘 —— 磁盘是异步 IO，
/// 同步不了；冷启动第一首仍会走一次 loading（那边另有 150ms 延迟才显示文案）。
///
/// 直连口那份优先：QQ 的歌它才带着译文，而 [findLyrics] 缓存里可能只是
/// 用来贴译文的那份逐字词（没有译文）。
LyricsFound? peekCachedLyrics(LyricQuery q) =>
    _directCache[q.key] ?? _cache[q.key];

/// 把直连口取到的词记进内存（进程内，不落盘）。
LyricsFound rememberDirectLyrics(LyricQuery q, LyricsFound found) {
  if (q.key.isEmpty || found.lrc.isEmpty) return found;
  if (_directCache.length >= _cacheLimit) {
    _directCache.remove(_directCache.keys.first);
  }
  _directCache[q.key] = found;
  return found;
}

/// 界面层唯一入口：先网易云（有 id 才问），再按链兜底。
///
/// 速度优先的三条约束（用户反复反馈「歌词加载太慢」后重排）：
/// 1. **行级先上屏**：第一家一给出行级 LRC 就先记下，其余几家只做「逐字升级」，
///    最多再等 [upgradeWindow]（默认 600ms）；拿到逐字就立刻收，拿不到就把手里的
///    行级结果先交出去 —— 绝不再为逐字死等 ttml-hub 那 1.6MB 索引。
/// 2. **整体封顶** [overall]（默认 8s）：任何一家卡死都不会让页面无限转圈。
/// 3. **磁盘缓存**：生产链路（没有注入假链）命中过一次就落盘，冷启动再进同一首
///    直接读盘，不再打网络。
///
/// 三家都没有就返回 [LyricsFound.none] ——「没收录」是一句真话，不拿纯音乐
/// 占位句或别人的词冒充。
/// 这份词的时间轴和这一版音频是不是「同一版」。
///
/// **只判「词比音频长」这一侧**：末句起点晚于音频结束 5s 以上，说明这份词里多出
/// 一整段（现场版 / 加长版 / 另一首歌），绝不可能是这一版 —— 唱不到音频之外去。
///
/// 反过来的「词比音频短」**故意不判**：长尾奏、大段器乐的曲子，词确实会早早收尾；
/// 拿它当判据会误杀真歌词（实测 `test/lyric_fallback_test.dart` 里几份正常词就
/// 落在这一侧）。源站能按时长筛候选的（lrclib 3s、酷狗 5s）本来也拦住了大部分
/// 「拿错版本」；这里兜的是 lunabeat 那种索引里根本没有时长的源。
///
/// 时长未知（听书、目录也没给）时一律放行：没有判据就不做判断。
bool lyricFitsDuration(Lrc lrc, Duration? audio) {
  if (lrc.isEmpty || audio == null || audio <= Duration.zero) return true;
  return lrc.lines.last.at <= audio + const Duration(seconds: 5);
}

Future<LyricsFound> findLyrics(
  LyricQuery q, {
  List<LyricFetcher>? chain,
  Future<Lrc> Function(int id)? netease,
  Set<String> excludeSources = const <String>{},
  Duration upgradeWindow = const Duration(milliseconds: 600),
  Duration overall = const Duration(seconds: 8),
}) async {
  final hit = _cache[q.key];
  if (hit != null) return hit;

  // 测试会注入假链，那种情况不读也不写磁盘 —— 上一次真跑的缓存不该顶掉用例。
  final useDisk = chain == null && netease == null;
  if (useDisk) {
    final disk = await LyricDiskCache.read(q.key);
    if (disk != null) return _remember(q, disk, persist: false);
  }

  var failed = false;
  // 整体超时且连行级都没拿到：算「这次没连上」，不能把空结果钉进缓存。
  var timedOut = false;
  final id = q.neteaseId;
  if (id != null && !excludeSources.contains('netease')) {
    // 守门 timer 在任何 await 之前就位：官方网易口即使永远不回，也绝不会
    // 把歌词页卡死。超时后标记 failed，继续走后面的兜底链。
    Timer? neteaseTimer;
    var neteaseTimedOut = false;
    final deadline = DateTime.now().add(overall);
    neteaseTimer = Timer(overall, () {
      neteaseTimedOut = true;
    });
    try {
      final remaining = deadline.difference(DateTime.now());
      final lrc = await (netease ?? neteaseLyric)(id).timeout(
        remaining > Duration.zero ? remaining : Duration.zero,
      );
      // 网易云自己就带 yrc 逐字，有词就是最优解，不用再去链上问一圈。
      if (lrc.isNotEmpty) {
        return _remember(q, LyricsFound(lrc, 'netease'), persist: useDisk);
      }
    } catch (_) {
      // 网易云这次没连上：链还得走，不能因为一家挂了就整页空态。
      failed = true;
    } finally {
      neteaseTimer.cancel();
      if (neteaseTimedOut) failed = true;
    }
  }

  var found = LyricsFound.none;
  LyricsFound? lineLevel;
  // 没歌名就没有可查的线索：宁可直接说没收录，也别拿空串去别人家撞运气。
  if (q.title.trim().isNotEmpty) {
    final rawFetchers = chain ?? defaultLyricChain(q);
    final fetchers = excludeSources.isEmpty
        ? rawFetchers
        : <LyricFetcher>[
            for (final f in rawFetchers)
              if (!excludeSources.contains(f.name)) f,
          ];
    if (fetchers.isNotEmpty) {
      final completer = Completer<LyricsFound?>();
      var active = 0;
      var next = 0;
      Timer? upgrade;
      final overallTimer = Timer(overall, () {
        if (completer.isCompleted) return;
        if (lineLevel == null) timedOut = true;
        completer.complete(lineLevel);
      });

      void finish(LyricsFound? r) {
        if (!completer.isCompleted) completer.complete(r);
      }

      void consider(LyricFetcher f, Lrc? lrc) {
        if (lrc == null || lrc.isEmpty) return;
        // 时长对不上就不是这一版音频的词 —— 连候选都不算，逐字也不例外。
        if (!lyricFitsDuration(lrc, q.duration)) return;
        final hit = LyricsFound(lrc, f.name);
        if (lrc.hasWords) {
          // 手里已有按时长筛过的行级词时，逐字词必须与它时间轴对齐才允许替换，
          // 防止无时长的 ttml-hub 用异版前奏把同步行级词顶歪。
          final ref = lineLevel;
          if (ref != null && !LyricParser.alignsInTime(lrc, ref.lrc)) {
            return;
          }
          if (!completer.isCompleted) {
            finish(hit);
          } else {
            // 行级已经先上屏，逐字晚到时悄悄升级**内存**缓存并广播，界面收到
            // 自己的键就无感换词（见 ActiveLyricController）。
            // 磁盘只在生产链路写（注入假链的测试不该落盘）。
            _upgradeCache(q, hit, persist: useDisk);
          }
        } else {
          lineLevel ??= hit;
        }
      }

      void maybeDone() {
        if (active == 0 && next >= fetchers.length) finish(lineLevel);
      }

      late void Function() startRest;

      void startFetcher(LyricFetcher f) {
        active++;
        next++;
        f
            .fetch(q)
            .then((lrc) => consider(f, lrc))
            .catchError((Object _) {
              // 同一家挂了不该挡住别家，但结果要能说出「连不上」。
              failed = true;
            })
            .whenComplete(() {
              active--;
              if (completer.isCompleted) return;
              // 手里已有行级结果：其余家当作「逐字升级」并行发出去，但顶多加
              // upgradeWindow 就交行级 —— 不能让用户为大索引干等。
              if (lineLevel != null) {
                startRest();
                upgrade ??= Timer(upgradeWindow, () => finish(lineLevel));
              } else {
                startRest();
              }
              maybeDone();
            });
      }

      startRest = () {
        while (next < fetchers.length) {
          startFetcher(fetchers[next]);
        }
      };

      startFetcher(fetchers[0]);
      final got = await completer.future;
      upgrade?.cancel();
      overallTimer.cancel();
      if (got != null) found = got;
    }
  }
  if (found.isEmpty && lineLevel != null) found = lineLevel!;
  // 拿到词了，但时间轴和这一版音频对不上（现场版 / 剪辑版 / 另一段母带）：
  // 当没拿到。摆一屏永远对不齐的词，比说一句「没收录」更糟 —— 用户会以为
  // 播放器坏了，而不是这一份词不是这首歌的。
  //
  // 链上的候选已经在 [consider] 里筛过一遍；这里留给**不经过链**的路径
  // （网易云按 id 直取、QQ 按 mid 直取，都是 [LyricsFound] 直接构造的）。
  if (!found.isEmpty && !lyricFitsDuration(found.lrc, q.duration)) {
    found = LyricsFound(Lrc.empty, found.source);
  }
  if (found.isEmpty && (failed || timedOut)) {
    found = const LyricsFound(Lrc.empty, '', failed: true);
  }
  // 「没连上」不写缓存：否则一次网络抖动会把这首歌钉死成失败态，直到
  // 128 条缓存被挤出。下次进歌词页应当重新试一次。
  if (found.isEmpty && found.failed) return found;
  return _remember(q, found, persist: useDisk);
}

/// 歌词文件里那些「不是歌词」的整行：版权声明、翻译归属、制作方。
final RegExp _metaLine = RegExp(
  r'著作权|版权|未经许可|翻译作品|歌词制作|LRC制作|校对\s*[:：]|上传者|'
  r'本歌词|以下歌词|翻译\s*[:：]|TME',
);

/// 掐掉抬头与版权行。
///
/// 网易云的 LRC 常以「歌名 - 歌手」起头、接着一整段 `词: A/B/C…` 与
/// `TME享有本翻译作品的著作权`，统统挂在 0 秒附近。它们进了时间轴，一开歌词页
/// 歌手还没开口，扫光已经在「当前行」上跑 —— 就是「一点开就开始动、但还没唱」
/// 「时间和歌词对不上」（YG 2026-11-23）。
///
/// 抬头只在**开头三行**里认歌名 / 歌手，免得把副歌里正好等于歌名的那句删掉。
Lrc stripLyricMeta(Lrc lrc, LyricQuery q) {
  if (lrc.isEmpty) return lrc;
  String norm(String s) =>
      s.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
  final title = q.title.trim();
  final artist = (q.artist ?? '').trim();
  final titleKey = norm(title);
  final artistKey = norm(artist);
  final headers = <String>{
    if (title.isNotEmpty) title,
    if (artist.isNotEmpty) artist,
    if (title.isNotEmpty && artist.isNotEmpty) ...<String>[
      '$title - $artist',
      '$title-$artist',
      '$artist - $title',
      '$artist-$title',
    ],
  }.map(norm).toSet();

  /// 抬头里常常只写其中一位歌手（`歌名 - 周杰伦`，而我们手里是「周杰伦、杨瑞代」）。
  /// 拆成单个名字再比，别指望整串被包含。
  final artistTokens = <String>{
    for (final part in artist.split(RegExp(r'[、,，/&]')))
      if (part.trim().length >= 2) norm(part),
  };

  /// 抬头长得五花八门（`A - B` / `A－B` / `A / B` / 只写歌名），别拿字符串相等
  /// 去赌：含歌名，且歌手整串或其中任一位对得上，就算抬头。
  bool looksLikeHeader(String text) {
    final n = norm(text);
    if (headers.contains(n)) return true;
    final hasTitle = titleKey.isNotEmpty && n.contains(titleKey);
    if (!hasTitle) return false;
    return (artistKey.isNotEmpty && n.contains(artistKey)) ||
        artistTokens.any(n.contains);
  }

  /// 译文那一格也常常塞着「TME享有本翻译作品的著作权」这种话。
  String? cleanTrans(String? tr) {
    final s = (tr ?? '').trim();
    if (s.isEmpty) return null;
    if (_metaLine.hasMatch(s) || looksLikeHeader(s)) return null;
    return tr;
  }

  final kept = <LyricLine>[];
  for (var i = 0; i < lrc.lines.length; i++) {
    final line = lrc.lines[i];
    final nearZero = line.at <= const Duration(seconds: 1);
    // 版权立场 / 翻译归属：只在开头认，正文里出现「版权」二字的歌词不该被吞。
    if (i < 8 && _metaLine.hasMatch(line.text)) continue;
    // 抬头：只在开头且贴着 0 秒。副歌里等于歌名的那句不动。
    if (i < 5 && nearZero && looksLikeHeader(line.text)) continue;
    // 名单行：缓存里存着改版前解析出来的旧数据，这里补一遍。
    if (i < 8 && LyricParser.isCreditLine(line.text)) continue;
    final tr = cleanTrans(line.translation);
    kept.add(
      tr == line.translation
          ? line
          : LyricLine(
              at: line.at,
              text: line.text,
              romaji: line.romaji,
              words: line.words,
              glyphs: line.glyphs,
              // 掐译文时别把对唱声部与和声一起丢了。
              agent: line.agent,
              bgLines: line.bgLines,
            ),
    );
  }
  var unchanged = kept.length == lrc.lines.length;
  for (var i = 0; unchanged && i < kept.length; i++) {
    if (!identical(kept[i], lrc.lines[i])) unchanged = false;
  }
  return unchanged ? lrc : Lrc.fromLines(kept);
}

/// 写内存缓存（LRU 粗暴版：满了就丢最早那条）；[persist] 时顺带落盘。
LyricsFound _remember(LyricQuery q, LyricsFound found, {bool persist = false}) {
  found = LyricsFound(
    stripLyricMeta(found.lrc, q),
    found.source,
    failed: found.failed,
  );
  if (_cache.length >= _cacheLimit) _cache.remove(_cache.keys.first);
  _cache[q.key] = found;
  if (persist && found.lrc.isNotEmpty && !found.failed) {
    unawaited(LyricDiskCache.write(q.key, found));
  }
  return found;
}

/// 行级先返回后，逐字晚到：把内存/磁盘缓存升级成逐字（不动已经上屏的那一屏）。
void _upgradeCache(LyricQuery q, LyricsFound hit, {bool persist = false}) {
  if (!hit.lrc.hasWords) return;
  final cur = _cache[q.key];
  if (cur != null && cur.lrc.hasWords) return;
  if (cur != null &&
      cur.lrc.isNotEmpty &&
      !LyricParser.alignsInTime(hit.lrc, cur.lrc)) {
    return;
  }
  _remember(q, hit, persist: persist);
  // 通知界面：这首词已经升到逐字，正在唱的那一屏可以无感换过去。
  if (!_upgradeEvents.isClosed) _upgradeEvents.add(q.key);
}

/// 歌词磁盘缓存：一首一条 JSON，进程重启后第一屏也是本地读盘。
///
/// 只存**词级**时间，字级用 [LyricParser.glyphsOf] 还原 —— 把同一份信息按字
/// 再拆一遍存是白占空间。目录口径与 CoverCache / AudioCache 一致（应用临时目录），
/// 清缓存时会被一起清掉，不影响正确性。
class LyricDiskCache {
  LyricDiskCache._();

  static Directory? _dir;
  static Directory? _dirOverride;
  static const int _maxFiles = 300;

  /// 测试用：换到独立的临时子目录，避免多个测试文件并发跑时互相删对方的缓存。
  static void useDirectory(Directory? dir) {
    _dirOverride = dir;
    _dir = null;
  }

  static Future<Directory> _directory() async {
    final known = _dir;
    if (known != null) return known;
    final dir =
        _dirOverride ?? Directory('${Directory.systemTemp.path}/gt_lyrics');
    if (!await dir.exists()) await dir.create(recursive: true);
    return _dir = dir;
  }

  static String _fileKey(String key) =>
      md5.convert(utf8.encode(key)).toString();

  static Future<LyricsFound?> read(String key) async {
    try {
      final dir = await _directory();
      final file = File('${dir.path}/${_fileKey(key)}.json');
      if (!await file.exists()) return null;
      final node = jsonDecode(await file.readAsString());
      if (node is! Map) return null;
      final linesNode = node['lines'];
      if (linesNode is! List || linesNode.isEmpty) return null;
      final lines = <LyricLine>[];
      for (final raw in linesNode) {
        if (raw is! Map) continue;
        final line = _lineFromNode(raw);
        if (line != null) lines.add(line);
      }
      if (lines.isEmpty) return null;
      return LyricsFound(
        Lrc.fromLines(lines),
        (node['source'] ?? '').toString(),
      );
    } catch (_) {
      return null;
    }
  }

  /// 一行歌词 → 落盘用的 JSON。
  ///
  /// `ag`（声部）/ `bg`（和声）是后加的字段：老缓存里没有它们，读的时候按
  /// null / 空表处理，所以升级不会让已缓存的歌读不出来。反过来，新写的缓存
  /// 老版本读不懂也没关系 —— 最坏只是重新联网取一次词。
  static Map<String, Object?> _lineToNode(LyricLine line) => <String, Object?>{
    'at': line.at.inMilliseconds,
    't': line.text,
    if (line.translation != null && line.translation!.isNotEmpty)
      'tr': line.translation,
    if (line.romaji != null && line.romaji!.isNotEmpty) 'rm': line.romaji,
    if (line.words.isNotEmpty)
      'w': <Object?>[
        for (final w in line.words)
          <Object?>[w.text, w.at.inMilliseconds, w.dur.inMilliseconds],
      ],
    if (line.agent != null && line.agent!.isNotEmpty) 'ag': line.agent,
    if (line.bgLines.isNotEmpty)
      'bg': <Object?>[for (final bg in line.bgLines) _lineToNode(bg)],
  };

  static LyricLine? _lineFromNode(Map raw) {
    final at = (raw['at'] as num?)?.toInt() ?? 0;
    final text = (raw['t'] ?? '').toString();
    if (text.isEmpty) return null;
    final tr = raw['tr'];
    final rm = raw['rm'];
    final words = <LyricWord>[];
    final wnode = raw['w'];
    if (wnode is List) {
      for (final w in wnode) {
        if (w is! List || w.length < 3) continue;
        words.add(
          LyricWord(
            text: w[0].toString(),
            at: Duration(milliseconds: (w[1] as num?)?.toInt() ?? 0),
            dur: Duration(milliseconds: (w[2] as num?)?.toInt() ?? 0),
          ),
        );
      }
    }
    final bg = <LyricLine>[];
    final bnode = raw['bg'];
    if (bnode is List) {
      for (final b in bnode) {
        if (b is! Map) continue;
        final line = _lineFromNode(b);
        if (line != null) bg.add(line);
      }
    }
    final agent = raw['ag'];
    return LyricLine(
      at: Duration(milliseconds: at),
      text: text,
      translation: tr is String && tr.isNotEmpty ? tr : null,
      // 老缓存没有 'rm'：读成 null，等于没开发音行。
      romaji: rm is String && rm.isNotEmpty ? rm : null,
      words: words,
      glyphs: words.isEmpty
          ? const <LyricGlyph>[]
          : LyricParser.glyphsOf(words),
      agent: agent is String && agent.isNotEmpty ? agent : null,
      bgLines: bg,
    );
  }

  static Future<void> write(String key, LyricsFound found) async {
    if (found.lrc.isEmpty || found.failed) return;
    try {
      final dir = await _directory();
      final node = <String, Object?>{
        'source': found.source,
        'lines': <Object?>[
          for (final line in found.lrc.lines) _lineToNode(line),
        ],
      };
      final file = File('${dir.path}/${_fileKey(key)}.json');
      await file.writeAsString(jsonEncode(node));
      await _trim(dir);
    } catch (_) {
      // 缓存失败只影响下次速度，不影响正确性。
    }
  }

  static Future<void> _trim(Directory dir) async {
    try {
      final files = <File>[];
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.json')) files.add(entity);
      }
      if (files.length <= _maxFiles) return;
      final stats = <({File file, DateTime at})>[];
      for (final f in files) {
        stats.add((file: f, at: (await f.stat()).modified));
      }
      stats.sort((a, b) => a.at.compareTo(b.at));
      for (var i = 0; i < stats.length - _maxFiles; i++) {
        try {
          await stats[i].file.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// 测试用：同步清空（用例之间不互相污染）。
  static void clearSync() {
    try {
      final dir =
          _dirOverride ??
          _dir ??
          Directory('${Directory.systemTemp.path}/gt_lyrics');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      _dir = null;
    } catch (_) {}
  }

  /// 当前歌词缓存占用：多少首、多少字节。
  ///
  /// 只数 `.json` —— 目录里除此之外没有别的东西（[write] 每首只写一条）。
  /// 只读统计默认吞掉扫描错误，避免把设置页带崩；清理后的核验要传 [strict]，
  /// 免得把扫描失败误报成「已经清空」。
  static Future<CacheUsage> usage({bool strict = false}) async {
    var bytes = 0;
    var count = 0;
    try {
      final dir = await _directory();
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        bytes += await entity.length();
        count += 1;
      }
    } catch (_) {
      if (strict) rethrow;
      return CacheUsage.empty;
    }
    return CacheUsage(bytes, count);
  }

  /// 清空歌词缓存：删掉磁盘上的 `.json`，并把内存里的词表/链路表一起清掉。
  ///
  /// 内存那两张表不清的话，用户点完「清空」再进歌词页仍是旧词（命中在内存里
  /// 就不会再回源），看起来像没清干净。永不抛：清不掉就留着。
  static Future<void> clear() async {
    try {
      final dir = await _directory();
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        try {
          await entity.delete();
        } catch (_) {
          // 单个文件删不掉（正被读）不影响其它文件。
        }
      }
    } catch (_) {
      // 目录读不到/删不掉只是占点空间，不该冒到设置页。
    }
    _cache.clear();
    _directCache.clear();
    _chainCache.clear();
  }
}

/// 测试用：清空缓存，避免用例之间互相污染。
void clearLyricFallbackCache() {
  _cache.clear();
  _directCache.clear();
  _chainCache.clear();
  LyricDiskCache.clearSync();
}
