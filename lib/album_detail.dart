import 'dart:convert';
import 'dart:io';

import 'music_feed.dart';
import 'music_platform.dart';
import 'music_qq.dart';

/// 专辑头上那一块：名字、艺人、来源、发行日期、曲目数、简介。
class AlbumProfile {
  const AlbumProfile({
    required this.id,
    required this.source,
    required this.name,
    this.artist = '',
    this.cover = '',
    this.date = '',
    this.trackCount = 0,
    this.desc = '',
  });

  final String id;
  final MusicPlatform source;
  final String name;
  final String artist;
  final String cover;

  /// 发行日期，统一印成 YYYY.MM.DD；取不到留空。
  final String date;
  final int trackCount;
  final String desc;

  AlbumProfile copyWith({int? trackCount, String? cover, String? desc}) =>
      AlbumProfile(
        id: id,
        source: source,
        name: name,
        artist: artist,
        cover: cover ?? this.cover,
        date: date,
        trackCount: trackCount ?? this.trackCount,
        desc: desc ?? this.desc,
      );
}

class AlbumDetail {
  const AlbumDetail({required this.profile, this.songs = const <MusicSong>[]});

  final AlbumProfile profile;
  final List<MusicSong> songs;
}

/// 专辑页取不到数据。
class AlbumUnavailable implements Exception {
  const AlbumUnavailable();
}

/// 专辑详情的取数。
///
/// 曲目走 [MusicFeed.songsOf]（网易云 `/api/album/{id}` 的 `album.songs`、
/// 酷狗 `album/song`），头上那块元信息另问一次：
/// - 网易云 `/api/album/{id}`：`album.name / picUrl / publishTime /
///   description / size / artist.name`
/// - 酷狗 `api/v3/album/info?albumid=`：`albumname / imgurl / publishtime /
///   intro / songcount / singername`
///
/// QQ / 咪咕 / 酷我 的专辑行没有元信息口（QQ 只有 smartbox 的名字与封面，
/// 曲目还得签名），落到 [AlbumProfile] 的兜底：用列表项自带的字段填，
/// 曲目空着由页面写「这家没给曲目」。
class AlbumDetailService {
  AlbumDetailService({HttpClient? client, this.songFetcher})
    : _client =
          client ??
          (HttpClient()..connectionTimeout = const Duration(seconds: 8)),
      _ownsClient = client == null;

  final HttpClient _client;

  /// 只有自己造的 HttpClient 才由这一层关；注入的外部 client 寿命归调用方。
  final bool _ownsClient;

  /// 页面销毁时关掉底层连接池（只有本服务自己持有 client 时才关）。
  void dispose() {
    if (_ownsClient) _client.close(force: true);
  }
  final Future<List<MusicSong>> Function(MusicPlaylist playlist)? songFetcher;

  static const String _ua =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  Future<AlbumDetail> load(MusicPlaylist playlist, {bool force = false}) async {
    List<MusicSong> songs;
    try {
      songs = await (songFetcher ?? MusicFeed.songsOf)(playlist);
    } catch (_) {
      songs = const <MusicSong>[];
    }
    AlbumProfile profile;
    try {
      profile = switch (playlist.source) {
        MusicPlatform.netease => await _netease(playlist),
        MusicPlatform.kugou => await _kugou(playlist),
        MusicPlatform.qq => await _qq(playlist),
        MusicPlatform.kuwo => await _kuwo(playlist),
        MusicPlatform.migu => await _migu(playlist),
      };
    } catch (_) {
      profile = _fallback(playlist);
    }
    final albumCover = profile.cover.isNotEmpty
        ? profile.cover
        : playlist.cover;
    final coveredSongs = [
      for (final s in songs)
        s.cover.isEmpty && albumCover.isNotEmpty
            ? s.copyWith(cover: albumCover)
            : s,
    ];
    if (profile.trackCount <= 0 && coveredSongs.isNotEmpty) {
      profile = profile.copyWith(trackCount: coveredSongs.length);
    }
    return AlbumDetail(profile: profile, songs: coveredSongs);
  }

  AlbumProfile _fallback(MusicPlaylist playlist) => AlbumProfile(
    id: playlist.id.toString(),
    source: playlist.source,
    name: playlist.name,
    cover: playlist.cover,
    trackCount: playlist.trackCount,
    desc: playlist.desc,
  );

  Future<AlbumProfile> _netease(MusicPlaylist playlist) async {
    final d = await _getJson(
      Uri.parse('https://music.163.com/api/album/${playlist.id}'),
      headers: const <String, String>{
        'Referer': 'https://music.163.com/',
        'Cookie': 'os=pc',
      },
    );
    final album = d['album'] is Map
        ? (d['album'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final artist = album['artist'] is Map
        ? (album['artist'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final cover = _secure(_str(album['picUrl']));
    return AlbumProfile(
      id: playlist.id.toString(),
      source: MusicPlatform.netease,
      name: _str(album['name']).isEmpty ? playlist.name : _str(album['name']),
      artist: _str(artist['name']),
      cover: cover.isEmpty ? playlist.cover : cover,
      date: _dateOf(_int(album['publishTime'])),
      trackCount: _int(album['size']),
      desc: _str(album['description']),
    );
  }

  Future<AlbumProfile> _kugou(MusicPlaylist playlist) async {
    final d = await _getJson(
      Uri.parse(
        'http://mobilecdn.kugou.com/api/v3/album/info?albumid=${playlist.id}',
      ),
    );
    final data = d['data'] is Map
        ? (d['data'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final cover = _kugouCover(_str(data['imgurl']), playlist.cover);
    return AlbumProfile(
      id: playlist.id.toString(),
      source: MusicPlatform.kugou,
      name: _str(data['albumname']).isEmpty
          ? playlist.name
          : _str(data['albumname']),
      artist: _str(data['singername']),
      cover: cover,
      // 酷狗 album/info 的 publishtime 是**字符串** `2025-08-15 00:00:00`
      // （album_share 那批也是），不是时间戳。按秒数解析会得到 0 → 退回
      // 「未知」；与 artist_detail 的专辑列表同一条口径：切掉时分秒、把 `-`
      // 换成 `.`。真给了数字的场合仍按时间戳走。
      date: _kugouDate(data['publishtime']),
      trackCount: _int(data['songcount']),
      desc: _str(data['intro']),
    );
  }

  /// QQ 专辑的元信息：同一支 fcg_v8_album_detail_cp，
  /// `data.getAlbumInfo`（Falbum_name / Fpublic_time / Fsinger_all）+
  /// `data.getAlbumDesc.Falbum_desc`。没有专辑 mid 就退回列表项字段。
  Future<AlbumProfile> _qq(MusicPlaylist playlist) async {
    if (playlist.mid.isEmpty) return _fallback(playlist);
    final d = await _getJson(
      Uri.parse(
        'https://c.y.qq.com/v8/fcg-bin/fcg_v8_album_detail_cp.fcg'
        '?albummid=${playlist.mid}&format=json&newsong=1',
      ),
      headers: const <String, String>{'Referer': 'https://y.qq.com/'},
    );
    if (d['code'] is int && d['code'] != 0) return _fallback(playlist);
    final data = d['data'] is Map
        ? (d['data'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final info = data['getAlbumInfo'] is Map
        ? (data['getAlbumInfo'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final desc = data['getAlbumDesc'] is Map
        ? (data['getAlbumDesc'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final name = _str(info['Falbum_name']);
    final publicTime = _str(info['Fpublic_time']);
    var cover = playlist.cover;
    if (cover.isEmpty && playlist.mid.isNotEmpty) {
      cover = qqAlbumCover(playlist.mid);
    }
    return AlbumProfile(
      id: playlist.mid,
      source: MusicPlatform.qq,
      name: name.isEmpty ? playlist.name : name,
      artist: _str(info['Fsinger_all']),
      cover: cover,
      date: publicTime.length >= 10 ? publicTime.substring(0, 10) : '',
      trackCount: playlist.trackCount,
      desc: _str(desc['Falbum_desc']),
    );
  }

  /// 酷我专辑元信息：`search.kuwo.cn/r.s?stype=albuminfo` 回的是单引号 JS
  /// 字面量，键值都是字符串。
  Future<AlbumProfile> _kuwo(MusicPlaylist playlist) async {
    final uri = Uri.parse(
      'http://search.kuwo.cn/r.s?pn=0&rn=3&stype=albuminfo'
      '&albumid=${playlist.id}&show_copyright_off=0&encoding=utf&vipver=MUSIC_9.1.0',
    );
    final req = await _client.getUrl(uri);
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    final res = await req.close().timeout(const Duration(seconds: 10));
    final raw = await res.transform(const Utf8Decoder(allowMalformed: true)).join();
    final decoded = json.decode(raw.replaceAll("'", '"'));
    final d = decoded is Map
        ? decoded.cast<String, dynamic>()
        : <String, dynamic>{};
    // hts_img 是酷我给的那份「可以直接上 https」的地址（img4.kuwo.cn），
    // img 字段则是老图床 http://img1.sycdn.kuwo.cn —— 只有 http，升级 https
    // 之后域名解析不了（见 secureImageUrl 的注释）。所以优先 hts_img。
    final cover = _secure(
      _str(d['hts_img']).isEmpty ? _str(d['img']) : _str(d['hts_img']),
    ).replaceAll(RegExp(r'/albumcover/\d+/'), '/albumcover/800/');
    return AlbumProfile(
      id: playlist.id.toString(),
      source: MusicPlatform.kuwo,
      name: _kuwoText(
        _str(d['name']).isEmpty ? playlist.name : _str(d['name']),
      ),
      artist: _kuwoText(_str(d['artist'])),
      cover: cover.isEmpty ? playlist.cover : cover,
      date: '',
      trackCount: _int(d['songnum']),
      desc: _kuwoText(_str(d['info'])),
    );
  }

  /// 酷我的专辑名/艺人/简介带着网页实体与反斜杠转义（实测 `Six&nbsp;Degrees`、
  /// `派伟俊\u0026周杰伦`），原样摆进标题就是乱码。
  static String _kuwoText(String raw) => decodeKuwoText(raw);

  /// 咪咕专辑元信息：`MIGUM3.0/resource/album/v2.0`。
  Future<AlbumProfile> _migu(MusicPlaylist playlist) async {
    final albumId = playlist.id > 0 ? playlist.id.toString() : playlist.mid;
    final d = await _getJson(
      Uri.parse(
        'https://app.c.nf.migu.cn/MIGUM3.0/resource/album/v2.0'
        '?albumId=$albumId',
      ),
    );
    final data = d['data'] is Map
        ? (d['data'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    var title = _str(data['title']);
    var artist = _str(data['singer']);
    if (title.isEmpty && artist.isEmpty) {
      // 数字专辑（resourceType=5）的 18 位 contentId 在 album/v2.0 里
      // 没有元信息，得从 resourceinfo 的 resource[0] 拿，materialId 再回查
      // album/v2.0 取干净的曲目数 / 发行日期 / 简介。
      final info = await _getJson(
        Uri.parse(
          'https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/resourceinfo.do'
          '?needSimple=00&resourceId=$albumId&resourceType=5',
        ),
        headers: const <String, String>{
          HttpHeaders.userAgentHeader: 'Android_migu',
        },
      );
      final resources = info['resource'];
      Map<String, dynamic>? res;
      if (resources is List && resources.isNotEmpty && resources.first is Map) {
        res = (resources.first as Map).cast<String, dynamic>();
      }
      if (res != null) {
        title = _str(res['title']);
        artist = _str(res['singer']);
        var cover = '';
        final imgs = res['imgItem'] ?? res['imgItems'];
        if (imgs is List) {
          for (final item in imgs) {
            if (item is Map) {
              cover = _secure(_str(item['img']));
              if (cover.isNotEmpty) break;
            }
          }
        } else if (_str(imgs).isNotEmpty) {
          cover = _secure(_str(imgs));
        }
        final total = _int(res['totalCount']);
        var date = _str(res['publishDate']);
        var desc = _str(res['summary']);
        final materialId = _str(res['materialId']);
        if (materialId.isNotEmpty && materialId != albumId && total <= 0) {
          final more = await _getJson(
            Uri.parse(
              'https://app.c.nf.migu.cn/MIGUM3.0/resource/album/v2.0'
              '?albumId=$materialId',
            ),
          );
          final moreData = more['data'] is Map
              ? (more['data'] as Map).cast<String, dynamic>()
              : const <String, dynamic>{};
          final moreTotal = _int(moreData['totalCount']);
          if (moreTotal > 0) {
            final moreImgs = moreData['imgItems'];
            if (moreImgs is List) {
              for (final item in moreImgs) {
                if (item is Map) {
                  final img = _secure(_str(item['img']));
                  if (img.isNotEmpty) cover = img;
                  break;
                }
              }
            }
          }
          if (date.isEmpty) date = _str(moreData['publishDate']);
          if (desc.isEmpty) desc = _str(moreData['summary']);
        }
        return AlbumProfile(
          id: albumId,
          source: MusicPlatform.migu,
          name: title.isEmpty ? playlist.name : title,
          artist: artist,
          cover: cover.isNotEmpty ? cover : playlist.cover,
          date: date,
          trackCount: total,
          desc: desc,
        );
      }
    }
    var cover = '';
    final imgs = data['imgItems'];
    if (imgs is List) {
      for (final item in imgs) {
        if (item is Map) {
          cover = _secure(_str(item['img']));
          if (cover.isNotEmpty) break;
        }
      }
    }
    return AlbumProfile(
      id: albumId,
      source: MusicPlatform.migu,
      name: title.isEmpty ? playlist.name : title,
      artist: artist,
      cover: cover.isEmpty ? playlist.cover : cover,
      date: _str(data['publishDate']),
      trackCount: _int(data['totalCount']),
      desc: _str(data['summary']),
    );
  }

  Future<Map<String, dynamic>> _getJson(
    Uri uri, {
    Map<String, String> headers = const <String, String>{},
  }) async {
    final req = await _client.getUrl(uri);
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    headers.forEach(req.headers.set);
    final res = await req.close().timeout(const Duration(seconds: 10));
    final body = await res.transform(const Utf8Decoder(allowMalformed: true)).join();
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException('HTTP ${res.statusCode}', uri: uri);
    }
    final decoded = json.decode(body);
    return decoded is Map
        ? decoded.cast<String, dynamic>()
        : <String, dynamic>{};
  }

  static String _kugouCover(String raw, String fallback) {
    if (raw.isEmpty) return fallback;
    final withSize = raw.contains('{size}')
        ? raw.replaceAll('{size}', '800')
        : raw;
    return _secure(withSize);
  }

  static String _dateOf(int value) {
    if (value <= 0) return '';
    // 酷狗偶尔给的是秒，网易云给的是毫秒。
    final millis = value < 100000000000 ? value * 1000 : value;
    final d = DateTime.fromMillisecondsSinceEpoch(millis);
    final mm = d.month.toString().padLeft(2, '0');
    final dd = d.day.toString().padLeft(2, '0');
    return '${d.year}.$mm.$dd';
  }

  static String _secure(String url) => secureImageUrl(url);

  /// 酷狗的发行日期：字符串 `2025-08-15 00:00:00` → `2025.08.15`；
  /// 真收到数字（别的口子偶尔给秒/毫秒时间戳）才退回 [_dateOf]。
  ///
  /// 与 `artist_detail.dart` 的专辑列表逐字同一条口径 —— 同一个日期在两页
  /// 显示成两种格式，用户只会以为其中一页是错的。
  static String _kugouDate(Object? v) {
    final raw = _str(v);
    if (raw.isNotEmpty) {
      final head = raw.split(' ').first.replaceAll('-', '.');
      // 只认 `YYYY.MM.DD` 这一种形状：`0` / 空串 / 别家的怪格式都退回时间戳。
      if (RegExp(r'^\d{4}\.\d{2}\.\d{2}$').hasMatch(head)) return head;
    }
    return _dateOf(_int(v));
  }

  static String _str(Object? v) => v == null ? '' : v.toString().trim();

  static int _int(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(_str(v)) ?? 0;
  }
}
