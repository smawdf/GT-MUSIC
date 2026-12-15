import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'music_feed.dart';
import 'music_lyrics.dart';
import 'music_platform.dart';

/// 咪咕的专辑 / 歌单详情（匿名，实测 2026-11-04）。
///
/// 两个口子：
/// - 专辑曲目 `MIGUM2.0/v1.0/content/queryAlbumSong?albumId=&pageNo=`
/// - 歌单曲目 `MIGUM3.0/resource/playlist/song/v2.0?playlistId=&pageNo=&pageSize=`
///
/// 注意咪咕的歌曲直链拿不到（listenSong 对任何 contentId 都回业务错误），
/// 所以这里只用于把「这张专辑/歌单里有哪些歌」列出来（详情页），不参与播放。
class MiguMusicClient implements MusicClient {
  MiguMusicClient({
    HttpClient? client,
    this.timeout = const Duration(seconds: 10),
  }) : _client = client ?? HttpClient();

  final HttpClient _client;
  final Duration timeout;

  /// 数字专辑的 `resourceId`（18 位 contentId）与曲目接口要的 `materialId`
  /// 不同；解析一次就记住，翻页时不必再问一次 resourceinfo。
  final Map<String, String> _digitalAlbumIdCache = <String, String>{};

  static const String _base = 'https://c.musicapp.migu.cn';
  static const String _api = 'https://app.c.nf.migu.cn';

  @override
  MusicPlatform get platform => MusicPlatform.migu;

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

  @override
  Future<List<MusicSong>> songsPage(
    MusicPlaylist playlist, {
    required int offset,
    int limit = 50,
  }) async {
    final id = playlist.id > 0 ? playlist.id.toString() : playlist.mid;
    if (id.isEmpty) return const <MusicSong>[];
    final size = limit <= 0 ? 50 : limit;
    final page = offset ~/ size + 1;
    if (playlist.kind == 'album') {
      var effectiveId = _digitalAlbumIdCache[id] ?? id;
      final body = await _get(
        Uri.parse(
          '$_api/MIGUM2.0/v1.0/content/queryAlbumSong'
          '?albumId=$effectiveId&pageNo=$page&pageSize=$size',
        ),
      );
      var songs = parseMiguAlbumSongs(body, limit: size);
      if (songs.isEmpty &&
          effectiveId == id &&
          (offset == 0 || _digitalAlbumIdCache[id] == null)) {
        final infoBody = await _get(
          Uri.parse(
            '$_api/MIGUM2.0/v1.0/content/resourceinfo.do'
            '?needSimple=00&resourceId=$id&resourceType=5',
          ),
        );
        final materialId = parseMiguDigitalAlbumMaterialId(infoBody);
        if (materialId.isNotEmpty && materialId != id) {
          _digitalAlbumIdCache[id] = materialId;
          effectiveId = materialId;
          final retryBody = await _get(
            Uri.parse(
              '$_api/MIGUM2.0/v1.0/content/queryAlbumSong'
              '?albumId=$effectiveId&pageNo=$page&pageSize=$size',
            ),
          );
          songs = parseMiguAlbumSongs(retryBody, limit: size);
        }
      }
      return songs;
    }
    final body = await _get(
      Uri.parse(
        '$_base/MIGUM3.0/resource/playlist/song/v2.0'
        '?pageNo=$page&pageSize=$size&playlistId=$id',
      ),
    );
    return parseMiguPlaylistSongs(body, limit: size);
  }

  Future<String> _get(Uri uri) async {
    try {
      final req = await _client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, 'Android_migu');
      final resp = await req.close().timeout(timeout);
      final body = await resp
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(timeout);
      if (resp.statusCode != HttpStatus.ok) {
        throw MusicFeedException('咪咕 HTTP ${resp.statusCode}');
      }
      return body;
    } on TimeoutException {
      throw const MusicFeedException('咪咕超时');
    } on SocketException {
      throw const MusicFeedException('咪咕连不上');
    }
  }

  /// 咪咕官方歌词：resourceinfo.do 取 lrcUrl / trcUrl，再拉原文。
  ///
  /// [idOrRid] 可以是裸 contentId，也可以是播放链路的 `mg:<contentId>[:<copyrightId>]`。
  /// 只有 copyrightId（`mg::cp`）时改走 copyrightId 参数，给只有版权的曲目兜底。
  Future<Lrc> lyric(String idOrRid, {String copyrightId = ''}) async {
    var contentId = idOrRid.trim();
    var cpId = copyrightId.trim();
    if (contentId.startsWith('mg:')) {
      final parts = contentId.substring(3).split(':');
      contentId = parts.isNotEmpty ? parts.first.trim() : '';
      if (parts.length > 1 && cpId.isEmpty) cpId = parts[1].trim();
    }
    final idParam = contentId.isNotEmpty
        ? 'resourceId=$contentId'
        : 'copyrightId=$cpId';
    if (contentId.isEmpty && cpId.isEmpty) return Lrc.empty;

    final info = await _get(
      Uri.parse(
        '$_api/MIGUM2.0/v1.0/content/resourceinfo.do'
        '?needSimple=00&$idParam&resourceType=2',
      ),
    );
    final urls = parseMiguLyricUrls(info);
    if (urls.lrcUrl.isEmpty) return Lrc.empty;

    final lrcText = await _get(Uri.parse(urls.lrcUrl));
    var trcText = '';
    if (urls.trcUrl.isNotEmpty) {
      try {
        trcText = await _get(Uri.parse(urls.trcUrl));
      } catch (_) {
        // 翻译轨拿不到不影响主歌词。
      }
    }
    return LyricParser.parse(lrcText, translation: trcText);
  }

  @override
  void close() => _client.close(force: true);
}

/// 专辑曲目：data.songList[]（无时长、无档位字段）。
List<MusicSong> parseMiguAlbumSongs(String body, {int limit = 1000}) {
  final root = _mapOf(_decode(body));
  final data = _mapOf(root?['data']);
  final list = data?['songList'];
  if (list is! List) return const <MusicSong>[];
  final out = <MusicSong>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOf(item);
    if (m == null) continue;
    final song = _songOf(m, albumFallback: '', coverFromImgs: true);
    if (song != null) out.add(song);
  }
  return out;
}

/// 数字专辑 `resourceinfo.do?...&resourceType=5` 里的真实曲目专辑 id。
///
/// 18 位 contentId 只是商品 id，`queryAlbumSong` 认的是 `resource[0].materialId`；
/// 取不到/结构不对时返回空串，让调用方维持原 id 不变。
String parseMiguDigitalAlbumMaterialId(String body) {
  final root = _mapOf(_decode(body));
  final resources = root?['resource'];
  if (resources is! List || resources.isEmpty) return '';
  final first = _mapOf(resources.first);
  if (first == null) return '';
  return _strOf(first['materialId']);
}

/// `resourceinfo.do?...&resourceType=2` 里的歌词 / 翻译轨地址。
/// 咪咕有时只给 http，歌词页是 https，统一升级避免混合内容被拦。
({String lrcUrl, String trcUrl}) parseMiguLyricUrls(String body) {
  final root = _mapOf(_decode(body));
  final resources = root?['resource'];
  if (resources is! List || resources.isEmpty) {
    return (lrcUrl: '', trcUrl: '');
  }
  final first = _mapOf(resources.first);
  if (first == null) return (lrcUrl: '', trcUrl: '');
  return (
    lrcUrl: _secure(_strOf(first['lrcUrl'])),
    trcUrl: _secure(_strOf(first['trcUrl'])),
  );
}

/// 歌单曲目：data.songList[]（有 duration / audioFormats / img1）。
List<MusicSong> parseMiguPlaylistSongs(String body, {int limit = 1000}) {
  final root = _mapOf(_decode(body));
  final data = _mapOf(root?['data']);
  final list = data?['songList'];
  if (list is! List) return const <MusicSong>[];
  final out = <MusicSong>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOf(item);
    if (m == null) continue;
    final song = _songOf(m, albumFallback: '', coverFromImgs: false);
    if (song != null) out.add(song);
  }
  return out;
}

MusicSong? _songOf(
  Map<String, Object?> m, {
  required String albumFallback,
  required bool coverFromImgs,
}) {
  final name = _strOf(m['songName']);
  final contentId = _strOf(m['contentId']);
  final copyrightId = _strOf(m['copyrightId']);
  if (name.isEmpty || contentId.isEmpty) return null;
  final albumRaw = _strOf(m['album']);
  final album = albumRaw.isEmpty ? albumFallback : albumRaw;
  final singers = _singersOf(m['singerList']);
  final artist = singers.isNotEmpty ? singers : _strOf(m['singer']);
  final cover = coverFromImgs ? _imgsCover(m['albumImgs']) : _imgCover(m);
  final quality = _qualityOf(m['audioFormats']);
  final id = int.tryParse(_strOf(m['songId'])) ?? 0;
  return MusicSong(
    id: id,
    name: name,
    artist: artist,
    album: album,
    cover: cover,
    seconds: _intOf(m['duration']),
    source: MusicPlatform.migu,
    rid: 'mg:$contentId:$copyrightId',
    quality: quality,
  );
}

String _singersOf(Object? raw) {
  if (raw is! List) return '';
  final names = <String>[];
  for (final item in raw) {
    final m = _mapOf(item);
    final name = _strOf(m?['name']);
    if (name.isNotEmpty) names.add(name);
  }
  return names.join(' / ');
}

String _imgCover(Map<String, Object?> m) {
  for (final key in const ['img1', 'img2', 'img3']) {
    final url = _strOf(m[key]);
    if (url.isNotEmpty) return _secure(url);
  }
  return '';
}

String _imgsCover(Object? raw) {
  if (raw is! List) return '';
  for (final item in raw) {
    final m = _mapOf(item);
    final url = _strOf(m?['img']);
    if (url.isNotEmpty) return _secure(url);
  }
  return '';
}

String _qualityOf(Object? raw) {
  if (raw is! List) return '';
  var best = '';
  var rank = -1;
  for (final item in raw) {
    final m = _mapOf(item);
    final type = _strOf(m?['formatType']).toUpperCase();
    final r = switch (type) {
      'ZPLY' => 7,
      'ZQ24' => 6,
      'SQ' => 5,
      'Z3D' => 4,
      'HQ' => 3,
      'PQ' => 2,
      _ => 0,
    };
    if (r > rank) {
      rank = r;
      best = switch (type) {
        'ZPLY' => '母带',
        'ZQ24' => '24bit',
        'SQ' => '无损',
        'Z3D' => '全景声',
        'HQ' => '320K',
        'PQ' => '128K',
        _ => '',
      };
    }
  }
  return best;
}

String _secure(String url) {
  if (url.startsWith('//')) return 'https:$url';
  if (url.startsWith('/')) return 'https://d.musicapp.migu.cn$url';
  if (url.startsWith('http://')) return 'https://${url.substring(7)}';
  return url;
}

Object? _decode(String body) {
  try {
    return jsonDecode(body);
  } on FormatException {
    return null;
  }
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
