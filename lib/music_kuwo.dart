import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'music_feed.dart';
import 'music_lyrics.dart';
import 'music_platform.dart';

/// 酷我官方歌词进程内缓存（musicId → Lrc）。
final Map<String, Lrc> _kuwoLyricCache = <String, Lrc>{};

/// 酷我的歌单 / 专辑详情（匿名，实测 2026-11-04）。
///
/// 酷我没有首页推荐口，但歌单与专辑各有一个稳定的匿名接口：
/// - 歌单 `nplserver.kuwo.cn/pl.svc?op=getlistinfo` -> 标准 JSON
/// - 专辑 `search.kuwo.cn/r.s?stype=albuminfo` -> 单引号 JS 字面量
class KuwoMusicClient implements MusicClient {
  KuwoMusicClient({
    HttpClient? client,
    this.timeout = const Duration(seconds: 10),
  }) : _client = client ?? HttpClient();

  final HttpClient _client;
  final Duration timeout;

  @override
  MusicPlatform get platform => MusicPlatform.kuwo;

  @override
  Future<List<MusicSong>> news() async => const <MusicSong>[];

  @override
  Future<List<MusicPlaylist>> playlists({String? cat}) async =>
      const <MusicPlaylist>[];

  @override
  Future<List<MusicPlaylist>> toplists() async => const <MusicPlaylist>[];

  @override
  Future<List<MusicSong>> songs(MusicPlaylist playlist) =>
      songsPage(playlist, offset: 0, limit: 1000);

  /// 酷我官方歌词：`m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=<id>`（匿名可用）。
  Future<Lrc> lyric(String musicId) async {
    // 播放链路的 rid 带 `kw:` 前缀；歌词口只认裸 musicId。
    final id = musicId.startsWith('kw:')
        ? musicId.substring(3).trim()
        : musicId.trim();
    if (id.isEmpty) return Lrc.empty;
    final cached = _kuwoLyricCache[id];
    if (cached != null) return cached;
    final primary = await _fetchLyricBody(
      Uri.parse(
        'http://m.kuwo.cn/newh5/singles/songinfoandlrc'
        '?musicId=$id&httpsStatus=1',
      ),
      referer: 'http://m.kuwo.cn/',
    );
    var lrc = primary.isEmpty ? Lrc.empty : LyricParser.normalize(parseKuwoLrcBody(primary));
    if (lrc.isEmpty) {
      // 部分曲目（如 351583919）主口回 `status: 301 音乐查询失败`；
      // 官网 openapi 的 data.lrclist[] 形状相同，接住这一批漏掉的歌。
      final fallback = await _fetchLyricBody(
        Uri.parse(
          'http://www.kuwo.cn/openapi/v1/www/lyric/getlyric?musicId=$id',
        ),
        referer: 'http://www.kuwo.cn/',
      );
      if (fallback.isNotEmpty) {
        lrc = LyricParser.normalize(parseKuwoLrcBody(fallback));
      }
    }
    if (lrc.isNotEmpty) {
      if (_kuwoLyricCache.length >= 128) {
        _kuwoLyricCache.remove(_kuwoLyricCache.keys.first);
      }
      _kuwoLyricCache[id] = lrc;
    }
    return lrc;
  }

  /// 取一次歌词原文；非 200、超时、连接失败一律当作「没有」，交给上层兜底。
  Future<String> _fetchLyricBody(Uri uri, {required String referer}) async {
    try {
      final req = await _client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
      req.headers.set(HttpHeaders.refererHeader, referer);
      final resp = await req.close().timeout(timeout);
      final body = await resp
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(timeout);
      return resp.statusCode == HttpStatus.ok ? body : '';
    } on TimeoutException {
      return '';
    } on SocketException {
      return '';
    }
  }

  @override
  /// [order] 只为统一艺术家页的调用口径；酷我没有可靠的发行时间排序参数，
  /// 需要按时间排时由 ArtistDetailService 在客户端按专辑日期兜底。
  Future<List<MusicSong>> songsPage(
    MusicPlaylist playlist, {
    required int offset,
    int limit = 50,
    String order = 'hot',
  }) async {
    final id = playlist.id > 0 ? playlist.id.toString() : playlist.mid;
    if (id.isEmpty) return const <MusicSong>[];
    final size = limit <= 0 ? 50 : limit;
    final page = offset ~/ size;
    List<MusicSong> songs;
    if (playlist.kind == 'artist') {
      final uri = Uri.parse(
        'http://search.kuwo.cn/r.s?stype=artist2music&artistid=$id&pn=$page'
        '&rn=$size&encoding=utf8&vipver=MUSIC_9.1.0',
      );
      final body = await _get(uri);
      songs = parseKuwoJsSongs(body, limit: size);
    } else if (playlist.kind == 'album') {
      final uri = Uri.parse(
        'http://search.kuwo.cn/r.s?pn=$page&rn=$size&stype=albuminfo'
        '&albumid=$id&show_copyright_off=0&encoding=utf&vipver=MUSIC_9.1.0',
      );
      final body = await _get(uri);
      songs = parseKuwoAlbumSongs(body, albumName: playlist.name, limit: size);
    } else {
      final uri = Uri.parse(
        'http://nplserver.kuwo.cn/pl.svc?op=getlistinfo&pid=$id&pn=$page'
        '&rn=$size&encode=utf8&keyset=pl2012&identity=kuwo&pcmp4=1'
        '&vipver=MUSIC_9.1.0_W1&newver=1',
      );
      final body = await _get(uri);
      songs = parseKuwoPlaylistSongs(body, limit: size);
    }
    return _withCovers(songs, fallbackCover: playlist.cover);
  }

  Future<List<MusicSong>> _withCovers(
    List<MusicSong> songs, {
    String fallbackCover = '',
  }) async {
    final missing = songs
        .where((s) => s.cover.isEmpty && s.rid.isNotEmpty)
        .toList();
    if (missing.isEmpty) return songs;
    final map = <String, String>{};
    await Future.wait(
      missing.map((s) async {
        final c = await _fetchCover(s.rid);
        if (c.isNotEmpty) map[s.rid] = c;
      }),
    );
    return [
      for (final s in songs)
        s.cover.isNotEmpty ? s : s.copyWith(cover: map[s.rid] ?? fallbackCover),
    ];
  }

  Future<String> _fetchCover(String rid) async {
    final cached = _coverCache[rid];
    if (cached != null) return cached;
    try {
      final uri = Uri.parse(
        'http://artistpicserver.kuwo.cn/pic.web?corp=kuwo&type=rid_pic&pictype=500&size=500&rid=$rid',
      );
      final raw = await _get(uri);
      final line = raw.trim().split(RegExp(r'[\r\n]+')).first.trim();
      if (line.startsWith('http')) {
        final sec = _secure(line);
        _coverCache[rid] = sec;
        return sec;
      }
    } catch (_) {}
    return '';
  }

  static final Map<String, String> _coverCache = <String, String>{};
  static void clearCoverCache() => _coverCache.clear();

  Future<String> _get(Uri uri) async {
    try {
      final req = await _client.getUrl(uri).timeout(timeout);
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0 Safari/537.36',
      );
      final resp = await req.close().timeout(timeout);
      final body = await resp
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(timeout);
      if (resp.statusCode != HttpStatus.ok) {
        throw MusicFeedException('酷我 HTTP ${resp.statusCode}');
      }
      return body;
    } on TimeoutException {
      throw const MusicFeedException('酷我超时');
    } on SocketException {
      throw const MusicFeedException('酷我连不上');
    }
  }

  @override
  void close() => _client.close(force: true);
}

/// 酷我音乐 rid → 纯数字曲库 id。
///
/// 认两种写法：带前缀的 `kw:123`（[MusicSong.playRid] 出来的形态，音乐链路用）
/// 和裸数字 `123`（老数据、听书链路残留）。认不出返回 null。
String? kuwoIdOf(String rid) {
  var s = rid.trim();
  if (s.startsWith(MusicPlatform.kuwo.ridPrefix)) {
    s = s.substring(MusicPlatform.kuwo.ridPrefix.length);
  }
  return RegExp(r'^\d+$').hasMatch(s) ? s : null;
}

/// 歌单详情是标准 JSON。
List<MusicSong> parseKuwoPlaylistSongs(String body, {int limit = 1000}) {
  final root = _mapOf(_decode(body));
  final list = root?['musiclist'];
  if (list is! List) return const <MusicSong>[];
  final out = <MusicSong>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOf(item);
    if (m == null) continue;
    final song = _songOf(m, albumFallback: '', coverFallback: '');
    if (song != null) out.add(song);
  }
  return out;
}

/// 酷我的 `artist2music` / `albuminfo` 都是单引号 JS 字面量 + `musiclist`。
List<MusicSong> parseKuwoJsSongs(String body, {int limit = 1000}) {
  final root = _mapOf(_decodeJs(body));
  final list = root?['musiclist'];
  if (list is! List) return const <MusicSong>[];
  final out = <MusicSong>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOf(item);
    if (m == null) continue;
    final song = _songOf(m, albumFallback: '', coverFallback: '');
    if (song != null) out.add(song);
  }
  return out;
}

/// 专辑详情是单引号 JS 字面量；字段与歌单不同（albumid/formats）。
List<MusicSong> parseKuwoAlbumSongs(
  String body, {
  String albumName = '',
  int limit = 1000,
}) {
  final root = _mapOf(_decodeJs(body));
  final list = root?['musiclist'];
  if (list is! List) return const <MusicSong>[];
  final albumCover = _secure(
    _strOf(root?['hts_img']).isNotEmpty
        ? _strOf(root?['hts_img'])
        : _strOf(root?['img']),
  ).replaceAll(RegExp(r'/albumcover/\d+/'), '/albumcover/500/');
  final out = <MusicSong>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOf(item);
    if (m == null) continue;
    final song = _songOf(
      m,
      albumFallback: albumName,
      coverFallback: albumCover,
    );
    if (song != null) out.add(song);
  }
  return out;
}

MusicSong? _songOf(
  Map<String, Object?> m, {
  required String albumFallback,
  required String coverFallback,
}) {
  final name = _text(_firstOf(m, const ['name', 'NAME', 'songname']));
  // 三个接口的 id 字段名各不相同：歌单是 id，歌手是 musicrid（MUSIC_123），
  // 专辑是 id。统一取第一个非空的再抠数字。
  final rid = _digitsOf(_firstOf(m, const ['id', 'musicrid', 'MUSICRID']));
  if (name.isEmpty || rid.isEmpty) return null;
  final artist = _text(_strOf(m['artist']));
  final albumRaw = _text(_strOf(m['album']));
  final album = albumRaw.isEmpty ? albumFallback : albumRaw;
  final seconds = _intOf(m['duration']);
  // 顺序有讲究：专辑封面（albumpic / web_albumpic_short）优先，img 常是
  // MV 的 wmvpic 截图（拍的是画面不是封面），只能当最后兜底。
  final pic = _firstOf(m, const [
    'albumpic',
    'web_albumpic_short',
    'pic',
    'musicPic',
    'img',
    'artistpic',
  ]);
  var cover = '';
  if (pic.startsWith('http')) {
    cover = _secure(pic);
  } else if (pic.isNotEmpty) {
    final normalized = pic.replaceAll(RegExp(r'^\d+/'), '500/');
    cover = _secure('https://img4.kuwo.cn/star/albumcover/$normalized');
  }
  if (cover.isEmpty && coverFallback.isNotEmpty) {
    cover = _secure(coverFallback);
  }
  final quality = _qualityOf(_strOf(m['formats']) + _strOf(m['FORMATS']));
  return MusicSong(
    id: int.tryParse(rid) ?? 0,
    name: name,
    artist: artist,
    album: album,
    cover: cover,
    seconds: seconds,
    source: MusicPlatform.kuwo,
    rid: rid,
    quality: quality,
  );
}

String _qualityOf(String formats) {
  final f = formats.toUpperCase();
  if (f.contains('ZPLY')) return '母带';
  if (f.contains('ZPGA501') || f.contains('ZPGA201')) return '全景声';
  if (f.contains('HIRFLAC')) return 'Hi-Res';
  if (f.contains('ALFLAC')) return '无损';
  if (f.contains('MP3H')) return '320K';
  if (f.contains('MP3128')) return '128K';
  return '';
}

String _firstOf(Map<String, Object?> m, List<String> keys) {
  for (final key in keys) {
    final v = _strOf(m[key]);
    if (v.isNotEmpty) return v;
  }
  return '';
}

String _text(String s) => decodeKuwoText(s);

String _secure(String url) => secureImageUrl(url);

String _digitsOf(String raw) => raw.replaceAll(RegExp(r'[^0-9]'), '');

Object? _decode(String body) {
  try {
    return jsonDecode(body);
  } on FormatException {
    return _decodeJs(body);
  }
}

/// 单引号 JS 字面量 -> JSON：把字符串外的单引号换成双引号。
Object? _decodeJs(String body) {
  final buf = StringBuffer();
  var quote = '';
  for (var i = 0; i < body.length; i++) {
    final ch = body[i];
    if (quote.isNotEmpty) {
      if (ch == '\\') {
        buf.write(ch);
        if (i + 1 < body.length) buf.write(body[++i]);
        continue;
      }
      if (ch == quote) {
        quote = '';
        buf.write('"');
      } else if (ch == '"') {
        buf.write('\\"');
      } else {
        buf.write(ch);
      }
      continue;
    }
    if (ch == "'") {
      quote = "'";
      buf.write('"');
    } else {
      buf.write(ch);
    }
  }
  try {
    return jsonDecode(buf.toString());
  } on FormatException {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }
}

/// 解析酷我 `songinfoandlrc` 返回的 `data.lrclist[]`：每条是
/// `{"lineLyric": "...", "time": "12.34"}`（秒浮点）。
Lrc parseKuwoLrcBody(String body) {
  final root = _mapOf(_decode(body));
  final data = _mapOf(root?['data']);
  final list = data?['lrclist'];
  if (list is! List || list.isEmpty) return Lrc.empty;
  final lines = <LyricLine>[];
  for (final item in list) {
    final m = _mapOf(item);
    if (m == null) continue;
    final text = _strOf(m['lineLyric']);
    if (text.isEmpty || LyricParser.isCreditLine(text)) continue;
    final sec = double.tryParse(_strOf(m['time']));
    if (sec == null || sec < 0 || !sec.isFinite) continue;
    lines.add(
      LyricLine(
        at: Duration(milliseconds: (sec * 1000).round()),
        text: text,
      ),
    );
  }
  return Lrc.fromLines(lines);
}

Map<String, Object?>? _mapOf(Object? v) {
  if (v is Map<String, Object?>) return v;
  if (v is Map) return v.map((k, val) => MapEntry(k.toString(), val));
  return null;
}

String _strOf(Object? v) => v == null ? '' : v.toString().trim();

int _intOf(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(_strOf(v)) ?? 0;
}
