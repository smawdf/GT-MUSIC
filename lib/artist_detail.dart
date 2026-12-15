import 'dart:convert';
import 'dart:io';

import 'music_feed.dart';
import 'music_kugou.dart';
import 'music_kuwo.dart';
import 'music_migu.dart';
import 'music_platform.dart';
import 'music_qq.dart';
import 'music_search_rows.dart';

/// 艺术家页曲目的排序口径。
enum ArtistSort {
  /// 热门：平台默认 / 热度顺序。
  hot,

  /// 发布时间：最新优先；平台没有服务端排序时按专辑发行日期在客户端兜底。
  latest,
}

/// 把源站写得五花八门的发行日期归一成 `YYYY.MM.DD` 字典序。
///
/// 只换分隔符、去首尾空白，不猜测缺字段：脏数据宁可留原样，也不要造一个
/// 看起来可信的日期。空串原样返回。
String normalizeReleaseDate(String raw) =>
    raw.trim().replaceAll('-', '.').replaceAll('/', '.');

/// 按发行时间从新到旧稳定排序专辑。
///
/// 热门口径完全沿用平台给的顺序；时间口径里无日期的专辑排在有日期的后面，
/// 日期相同的保持原相对顺序（用下标做 tie-break，不依赖 List.sort 的稳定性）。
List<ArtistAlbum> sortArtistAlbums(List<ArtistAlbum> albums, ArtistSort sort) {
  if (sort == ArtistSort.hot) return List<ArtistAlbum>.of(albums);
  final indexed = <(int, String, ArtistAlbum)>[
    for (var i = 0; i < albums.length; i++)
      (i, normalizeReleaseDate(albums[i].date), albums[i]),
  ];
  indexed.sort((a, b) {
    final aDated = a.$2.isNotEmpty;
    final bDated = b.$2.isNotEmpty;
    if (aDated != bDated) return aDated ? -1 : 1;
    if (aDated && a.$2 != b.$2) return b.$2.compareTo(a.$2);
    return a.$1.compareTo(b.$1);
  });
  return [for (final entry in indexed) entry.$3];
}

/// 这张专辑是不是单曲 / EP（1~3 首）。无曲目数的平台记录不算。
bool isArtistSingleOrEp(ArtistAlbum album) =>
    album.trackCount > 0 && album.trackCount <= 3;

/// 按专辑发行日期给曲目排序：服务端没有时间排序口时的兜底。
///
/// 专辑名 trim + 小写后建索引；重名时保留最新的日期。没有匹配到有日期专辑
/// 的曲目留在末尾，并保持它们原来的相对顺序。
List<MusicSong> sortArtistSongsByDateFallback(
  List<MusicSong> songs,
  List<ArtistAlbum> albums,
) {
  final dates = <String, String>{};
  for (final album in albums) {
    final name = album.name.trim().toLowerCase();
    final date = normalizeReleaseDate(album.date);
    if (name.isEmpty || date.isEmpty) continue;
    final old = dates[name];
    if (old == null || date.compareTo(old) > 0) dates[name] = date;
  }
  final indexed = <(int, String, MusicSong)>[
    for (var i = 0; i < songs.length; i++)
      (i, dates[songs[i].album.trim().toLowerCase()] ?? '', songs[i]),
  ];
  indexed.sort((a, b) {
    final aDated = a.$2.isNotEmpty;
    final bDated = b.$2.isNotEmpty;
    if (aDated != bDated) return aDated ? -1 : 1;
    if (aDated && a.$2 != b.$2) return b.$2.compareTo(a.$2);
    return a.$1.compareTo(b.$1);
  });
  return [for (final entry in indexed) entry.$3];
}

String _miguStr(Object? v) => v == null ? '' : v.toString().trim();

int _miguInt(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(_miguStr(v)) ?? 0;
}

/// 咪咕 `resourceinfo.do?resourceType=2002` 里的艺人档案（纯解析，便于单测）。
({String name, String cover, String desc}) parseMiguArtistProfile(
  Map<String, dynamic> root, {
  MusicSearchRow? row,
}) {
  final resources = root['resource'];
  Map<String, dynamic>? m;
  if (resources is List && resources.isNotEmpty && resources.first is Map) {
    m = (resources.first as Map).cast<String, dynamic>();
  }
  if (m == null) return (name: '', cover: '', desc: '');
  String pickCover(Object? raw) {
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          final url = _miguStr(item['img'] ?? item['pic'] ?? item['url']);
          if (url.isNotEmpty) return secureImageUrl(url);
        }
      }
      return '';
    }
    return _miguStr(raw).isEmpty ? '' : secureImageUrl(_miguStr(raw));
  }

  final cover = pickCover(m['imgs'] ?? m['miguSingerPicItems'] ?? m['img']);
  var name = _miguStr(m['singer'] ?? m['name']);
  if (name.isEmpty) name = row?.title ?? '';
  return (name: name, cover: cover, desc: _miguStr(m['summary'] ?? m['desc']));
}

/// 咪咕 `singer/song/v1.0` 的 `data.songItems[]`（纯解析，便于单测）。
List<MusicSong> parseMiguArtistSongs(Map<String, dynamic> root) {
  final data = root['data'] is Map
      ? (root['data'] as Map).cast<String, dynamic>()
      : const <String, dynamic>{};
  final items = data['songItems'];
  if (items is! List) return const <MusicSong>[];
  final out = <MusicSong>[];
  for (final item in items) {
    if (item is! Map) continue;
    final m = item.cast<String, dynamic>();
    final name = _miguStr(m['songName'] ?? m['name']);
    final contentId = _miguStr(m['contentId']);
    if (name.isEmpty || contentId.isEmpty) continue;
    final copyrightId = _miguStr(m['copyrightId']);
    final singers = m['singerList'];
    var artist = _miguStr(m['singer']);
    if (singers is List) {
      final names = <String>[
        for (final s in singers)
          if (s is Map && _miguStr(s['name']).isNotEmpty) _miguStr(s['name']),
      ];
      if (names.isNotEmpty) artist = names.join(' / ');
    }
    String coverOf(Object? raw) {
      if (raw is List) {
        for (final c in raw) {
          if (c is Map) {
            final url = _miguStr(c['img']);
            if (url.isNotEmpty) return secureImageUrl(url);
          }
        }
        return '';
      }
      final url = _miguStr(raw);
      return url.isEmpty ? '' : secureImageUrl(url);
    }

    var cover = coverOf(m['img1'] ?? m['img2'] ?? m['img3']);
    if (cover.isEmpty) cover = coverOf(m['albumImgs']);
    final seconds = _miguInt(m['duration'] ?? m['length']);
    out.add(
      MusicSong(
        id: _miguInt(m['songId']),
        name: name,
        artist: artist,
        album: _miguStr(m['album']),
        cover: cover,
        seconds: seconds,
        source: MusicPlatform.migu,
        rid: copyrightId.isEmpty
            ? 'mg:$contentId'
            : 'mg:$contentId:$copyrightId',
      ),
    );
  }
  return out;
}

/// 咪咕 `search_all.do?searchSwitch={"album":1}` 的 `albumResultData.result[]`。
List<ArtistAlbum> parseMiguArtistAlbums(
  Map<String, dynamic> root, {
  required String name,
}) {
  final data = root['albumResultData'] is Map
      ? (root['albumResultData'] as Map).cast<String, dynamic>()
      : const <String, dynamic>{};
  final items = data['result'];
  if (items is! List) return const <ArtistAlbum>[];
  final matched = <ArtistAlbum>[];
  final all = <ArtistAlbum>[];
  for (final item in items) {
    if (item is! Map) continue;
    final m = item.cast<String, dynamic>();
    final albumName = _miguStr(m['name'] ?? m['album']);
    if (albumName.isEmpty) continue;
    var cover = '';
    final imgs = m['img'] ?? m['imgs'] ?? m['albumImgs'];
    if (imgs is List) {
      for (final c in imgs) {
        if (c is Map) {
          final url = _miguStr(c['img'] ?? c['url']);
          if (url.isNotEmpty) {
            cover = secureImageUrl(url);
            break;
          }
        }
      }
    } else if (_miguStr(imgs).isNotEmpty) {
      cover = secureImageUrl(_miguStr(imgs));
    }
    final album = ArtistAlbum(
      id: _miguInt(m['albumId'] ?? m['id']),
      name: albumName,
      cover: cover,
      trackCount: _miguInt(m['totalCount'] ?? m['songCount']),
      date: normalizeReleaseDate(_miguStr(m['publishDate'] ?? m['date'])),
    );
    all.add(album);
    final singer = _miguStr(m['singer'] ?? m['author']);
    if (singer.isNotEmpty && singer == name) matched.add(album);
  }
  return matched.isEmpty ? all : matched;
}

/// 一位歌手的专辑卡片。
class ArtistAlbum {
  const ArtistAlbum({
    required this.id,
    required this.name,
    this.mid = '',
    this.cover = '',
    this.trackCount = 0,
    this.date = '',
  });

  final int id;
  final String name;

  /// QQ 的 albumMid（数字 id 不是 QQ 的曲目键）。
  final String mid;
  final String cover;
  final int trackCount;

  /// 发行日期，统一印成 YYYY.MM.DD；取不到留空。
  final String date;
}

/// 一位「相似艺人」：右侧滑轨上的圆形头像项。
///
/// source 用搜索源的短 id（'wy' / 'qq' …），点开时直接拼成 [MusicSearchRow]，
/// 艺术家页就能按同一条链路加载下一个人。
class SimilarArtist {
  const SimilarArtist({
    required this.id,
    required this.name,
    this.cover = '',
    required this.source,
  });

  final String id;
  final String name;
  final String cover;
  final String source;
}

/// 艺术家头上那一块：名字、别名、平台、作品数。
class ArtistProfile {
  const ArtistProfile({
    required this.id,
    required this.source,
    required this.name,
    this.aliases = '',
    this.cover = '',
    this.desc = '',
    this.songCount = 0,
    this.albumCount = 0,
  });

  final String id;
  final MusicSearchSource source;
  final String name;
  final String aliases;
  final String cover;
  final String desc;
  final int songCount;
  final int albumCount;
}

class ArtistDetail {
  const ArtistDetail({
    required this.profile,
    this.albums = const <ArtistAlbum>[],
    this.songs = const <MusicSong>[],
    this.similarArtists = const <SimilarArtist>[],
  });

  final ArtistProfile profile;
  final List<ArtistAlbum> albums;
  final List<MusicSong> songs;
  final List<SimilarArtist> similarArtists;
}

/// 在专辑表里挑一张「最新发布」。
///
/// 日期是 YYYY.MM.DD 的字典序，最大的就是最新；没有日期的专辑排在有日期的
/// 后面。全部没有日期时退回第一张 —— 这是源站给的顺序，比硬造一个日期可靠。
ArtistAlbum? pickLatestRelease(List<ArtistAlbum> albums) {
  if (albums.isEmpty) return null;
  ArtistAlbum? best;
  String bestDate = '';
  for (final album in albums) {
    // 各家日期分隔符不一样（QQ 是 `YYYY-MM-DD`，网易云 / 酷狗 / 酷我是
    // `YYYY.MM.DD`）：不归一就变成字面量比较，`2026-10-01` 会永远输给
    // `2025.12.31`（'-' < '.'），「最新发布」反而挑到旧专辑。
    final date = normalizeReleaseDate(album.date);
    if (date.isEmpty) continue;
    if (best == null || date.compareTo(bestDate) > 0) {
      best = album;
      bestDate = date;
    }
  }
  return best ?? albums.first;
}

/// 艺术家页取不到数据（同名在酷狗也找不到人）。
class ArtistUnavailable implements Exception {
  const ArtistUnavailable();
}

/// 艺术家详情的取数。
///
/// 匿名能拿到「人 + 专辑 + 曲目」的只有两家：
/// - 网易云 `/api/artist/albums/{id}?limit=`（artist 里带 alias / musicSize /
///   albumSize / picUrl，hotAlbums 带 name / size / publishTime / picUrl）
/// - 酷狗 `api/v3/singer/info` + `api/v3/singer/album`（imgurl 里的 {size}
///   要换成 480 才是真图）
///
/// QQ / 酷我 / 咪咕的歌手行只有名字，所以点进来时按名字去酷狗搜同一个人，
/// 用酷狗那份数据把这一页填满 —— 比「这家没有接口」的一句话有用。
class ArtistDetailService {
  ArtistDetailService({
    HttpClient? client,
    this.songFetcher,
    this.moreFetcher,
    this.albumMoreFetcher,
    this.similarFetcher,
    this.sortedSongsFetcher,
    this.artistFinder,
    this.preferredSources,
  }) : _client =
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

  /// 「加载更多」的取数（测试注入用）。生产走 [MusicFeed.songsPage]。
  final Future<List<MusicSong>> Function(MusicPlaylist playlist, int offset)?
  moreFetcher;

  /// 「再取一页专辑」的取数（测试注入用）。生产按平台各自分页（见 [moreAlbums]）。
  final Future<List<ArtistAlbum>> Function(ArtistProfile profile, int offset)?
  albumMoreFetcher;

  /// 「相似艺人」的注入口（测试注入 / 宿主自定义源）。
  /// 生产按平台各自实现，目前只有网易云 `/api/simi/artist` 匿名可用。
  final Future<List<SimilarArtist>> Function(ArtistProfile profile)?
  similarFetcher;

  /// 可切换到的平台（按展示顺序）。咪咕没有匿名歌手检索口，不在其中。
  static const List<MusicSearchSource> switchableSources = <MusicSearchSource>[
    MusicSearchSource.netease,
    MusicSearchSource.qq,
    MusicSearchSource.kugou,
    MusicSearchSource.kuwo,
  ];

  /// 按排序口径取曲目的注入口（测试 / 宿主自定义源）。
  final Future<List<MusicSong>> Function(
    ArtistProfile profile,
    ArtistSort sort,
    int offset,
  )?
  sortedSongsFetcher;

  /// 跨平台找人的注入口（测试 / 宿主自定义源）。
  final Future<MusicSearchRow?> Function(String name, MusicSearchSource target)?
  artistFinder;

  /// 按名字兜底找歌手时的用户首选平台顺序（来自首页账号排序）；为空时按
  /// 「原平台 → [switchableSources]」依次回退，不再写死酷狗。
  List<MusicSearchSource>? preferredSources;

  /// 再取一页这位艺术家的曲目。没有分页口的平台回空表，界面据此收起那行键。
  Future<List<MusicSong>> more(ArtistProfile profile, {required int offset}) {
    final platform = profile.source.platform;
    if (platform == null) return Future<List<MusicSong>>.value(const []);
    final playlist = MusicPlaylist(
      id: int.tryParse(profile.id) ?? 0,
      mid: platform == MusicPlatform.qq ? profile.id : '',
      name: profile.name,
      source: platform,
      kind: 'artist',
    );
    final fetcher = moreFetcher;
    if (fetcher != null) return fetcher(playlist, offset);
    return MusicFeed.songsPage(
      playlist,
      offset: offset,
      client: _clientFor(platform),
    );
  }

  /// 生成一个走本服务 HTTP 出口的平台客户端。
  ///
  /// 生产里它和 [MusicFeed.songsPage] 默认造出来的客户端等价；注入了假
  /// HttpClient 的测试因此也能在同一条真实分页链路上断言请求参数。
  /// 调用方（[MusicFeed.songsPage]）不会替它调 close，连接寿命归本服务。
  MusicClient _clientFor(MusicPlatform platform) => switch (platform) {
    MusicPlatform.netease => HttpMusicClient(client: _client),
    MusicPlatform.qq => QqMusicClient(client: _client),
    MusicPlatform.kugou => KugouMusicClient(client: _client),
    MusicPlatform.kuwo => KuwoMusicClient(client: _client),
    MusicPlatform.migu => MiguMusicClient(client: _client),
  };

  /// 按 [sort] 取一页歌手曲目。热门口径与 [more] 完全一致。
  ///
  /// 网易云 / QQ / 酷狗有服务端时间排序；酷我和注入了 [moreFetcher] 的测试源
  /// 只能按已取得的专辑发行日期在客户端兜底（[sortArtistSongsByDateFallback]）。
  Future<List<MusicSong>> songsBySort(
    ArtistProfile profile, {
    required ArtistSort sort,
    required int offset,
    List<ArtistAlbum> albums = const <ArtistAlbum>[],
  }) async {
    final fetcher = sortedSongsFetcher;
    if (fetcher != null) return fetcher(profile, sort, offset);
    if (sort == ArtistSort.hot) return more(profile, offset: offset);

    if (moreFetcher != null || profile.source == MusicSearchSource.kuwo) {
      final list = await more(profile, offset: offset);
      return sortArtistSongsByDateFallback(list, albums);
    }
    final platform = profile.source.platform;
    if (platform == null) return const <MusicSong>[];
    final playlist = MusicPlaylist(
      id: int.tryParse(profile.id) ?? 0,
      mid: platform == MusicPlatform.qq ? profile.id : '',
      name: profile.name,
      source: platform,
      kind: 'artist',
    );
    return MusicFeed.songsPage(
      playlist,
      offset: offset,
      order: 'time',
      client: _clientFor(platform),
    );
  }

  /// 首屏一次取的专辑数（也要快出首屏，剩下的靠 [moreAlbums] 续接）。
  static const int albumLimit = 12;

  /// 每页续接的专辑数。各家分页口都按 offset 算页码（见各 `_*AlbumsPage`）。
  static const int albumPageSize = 12;

  /// 「再取一页这位歌手的专辑」。没有分页口的平台回空表，界面据此收起续接。
  ///
  /// 首次 `load` 只取 [albumLimit] 张让页面尽快出来，剩下的由艺术家页
  /// 在后台按 offset 一页页续接，直到某页不满/为空 —— 这样既不让首屏等
  /// 长列表，也不会像以前那样永远停在 12 张。
  Future<List<ArtistAlbum>> moreAlbums(
    ArtistProfile profile, {
    required int offset,
  }) {
    final fetcher = albumMoreFetcher;
    if (fetcher != null) return fetcher(profile, offset);
    final source = profile.source;
    return switch (source) {
      MusicSearchSource.netease => _neteaseAlbumsPage(profile.id, offset),
      MusicSearchSource.qq =>
        profile.id.isEmpty
            ? Future<List<ArtistAlbum>>.value(const <ArtistAlbum>[])
            : _qqAlbumsPage(profile.id, offset),
      MusicSearchSource.kuwo => _kuwoAlbumsPage(profile.id, offset),
      MusicSearchSource.kugou => _kugouAlbumsPage(profile.id, offset),
      _ => Future<List<ArtistAlbum>>.value(const <ArtistAlbum>[]),
    };
  }

  Future<List<ArtistAlbum>> _neteaseAlbumsPage(String id, int offset) async {
    final d = await _getJson(
      Uri.parse(
        'https://music.163.com/api/artist/albums/$id'
        '?limit=$albumPageSize&offset=$offset',
      ),
      headers: const <String, String>{
        'Referer': 'https://music.163.com/',
        'Cookie': 'os=pc',
      },
    );
    return _neteaseAlbumsOf(d['hotAlbums']);
  }

  Future<List<ArtistAlbum>> _qqAlbumsPage(String mid, int offset) async {
    final body = jsonEncode(<String, Object?>{
      'comm': <String, Object?>{'ct': '20', 'cv': '1602', 'uin': '0'},
      'req': <String, Object?>{
        'module': 'music.musichallAlbum.AlbumListServer',
        'method': 'GetAlbumList',
        'param': <String, Object?>{
          'singerMid': mid,
          'begin': offset,
          'num': albumPageSize,
          'order': 1,
        },
      },
    });
    final enc = Uri.encodeComponent(body);
    final json = await _getJson(
      Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg?format=json&data=$enc'),
      headers: const <String, String>{'Referer': 'https://y.qq.com/'},
    );
    final list = (json['req'] is Map) ? (json['req'] as Map)['data'] : null;
    final raw = (list is Map) ? list['albumList'] : null;
    return _qqAlbumsOf(raw);
  }

  Future<List<ArtistAlbum>> _kuwoAlbumsPage(String id, int offset) async {
    final pn = offset ~/ albumPageSize;
    final raw = await _getText(
      Uri.parse(
        'http://search.kuwo.cn/r.s?stype=albumlist&artistid=$id&pn=$pn'
        '&rn=$albumPageSize&encoding=utf8&vipver=MUSIC_9.1.0',
      ),
    );
    return _kuwoAlbumsOf(_kuwoJson(raw)?['albumlist']);
  }

  Future<List<ArtistAlbum>> _kugouAlbumsPage(String id, int offset) async {
    final page = offset ~/ albumPageSize + 1;
    final json = await _getJson(
      Uri.parse(
        'http://mobilecdn.kugou.com/api/v3/singer/album?singerid=$id'
        '&page=$page&pagesize=$albumPageSize',
      ),
    );
    final data = json['data'] is Map
        ? (json['data'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    return _kugouAlbumsOf(data['info']);
  }

  static List<ArtistAlbum> _neteaseAlbumsOf(Object? raw) => <ArtistAlbum>[
    for (final m in _list(raw))
      if (m is Map)
        ArtistAlbum(
          id: _int(m['id']),
          name: _str(m['name']),
          cover: _secure(_str(m['picUrl'])),
          trackCount: _int(m['size']),
          date: _dateOf(_int(m['publishTime'])),
        ),
  ];

  static List<ArtistAlbum> _qqAlbumsOf(Object? raw) => <ArtistAlbum>[
    for (final m in _list(raw))
      if (m is Map)
        ArtistAlbum(
          id: 0,
          mid: _str(m['albumMid']),
          name: _str(m['albumName']).isEmpty
              ? _str(m['albumTranName'])
              : _str(m['albumName']),
          cover: _str(m['albumMid']).isEmpty
              ? ''
              : qqAlbumCover(_str(m['albumMid'])),
          trackCount: 0,
          // QQ 的 publishDate 是 `YYYY-MM-DD`：与其它平台的 `YYYY.MM.DD`
          // 统一后再参与「最新发布」比较与展示。
          date: normalizeReleaseDate(_str(m['publishDate'])),
        ),
  ];

  static List<ArtistAlbum> _kuwoAlbumsOf(Object? raw) => <ArtistAlbum>[
    for (final m in _list(raw))
      if (m is Map)
        ArtistAlbum(
          id: _int(m['albumid']),
          name: _str(m['name']).isEmpty ? _str(m['title']) : _str(m['name']),
          cover: _secureKuo(
            _str(m['hts_img']).isEmpty ? _str(m['img']) : _str(m['hts_img']),
          ).replaceAll(RegExp(r'/albumcover/\d+/'), '/albumcover/500/'),
          trackCount: _int(m['musiccnt']),
          date: _str(m['pub']).replaceAll('-', '.'),
        ),
  ];

  static List<ArtistAlbum> _kugouAlbumsOf(Object? raw) => <ArtistAlbum>[
    for (final m in _list(raw))
      if (m is Map)
        ArtistAlbum(
          id: _int(m['albumid']),
          name: _str(m['albumname']),
          cover: _int(m['albumid']) > 0
              ? 'https://imge.kugou.com/soft/collection/'
                    '${_int(m['albumid'])}.jpg'
              : '',
          trackCount: _int(m['songcount']),
          date: _str(m['publishtime']).split(' ').first.replaceAll('-', '.'),
        ),
  ];

  static const String _ua =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  /// 真正的 artist id 必须是纯数字。专辑页的「艺人」链接写的是
  /// `album:周杰伦` / `replay:周杰伦` 这种合成 id，直接塞进
  /// `/api/artist/albums/{id}` 或 `singerid=` 只会拿到空结果。
  static bool _isNumericId(String id) => RegExp(r'^\d+$').hasMatch(id.trim());

  static bool _isSyntheticId(String id) =>
      id.startsWith('album:') || id.startsWith('replay:');

  Future<ArtistDetail> load(MusicSearchRow row) async {
    final direct = await _tryLoadDirect(row);
    if (direct != null) return direct;
    // 合成 id（album:/replay:）、缺 singerMid 的 QQ 入口或无匿名歌手口的源：
    // 不再固定写死酷狗，改为按「当前来源 → 用户首选平台顺序 → 其余可切换平台」
    // 依次按名字查找并加载，任一家失败自动顺延。
    return _resolveByNameOrThrow(row, preferredSources: preferredSources);
  }

  Future<ArtistDetail?> _tryLoadDirect(MusicSearchRow row) {
    if (row.source == MusicSearchSource.qq) {
      return row.mid.isNotEmpty
          ? _qq(row.mid, row)
          : Future<ArtistDetail?>.value(null);
    }
    final id = row.id.trim();
    if (_isSyntheticId(id) || !_isNumericId(id)) {
      return Future<ArtistDetail?>.value(null);
    }
    return switch (row.source) {
      MusicSearchSource.netease => _netease(id, row),
      MusicSearchSource.kugou => _kugou(id, row),
      MusicSearchSource.kuwo => _kuwo(id, row),
      MusicSearchSource.migu => _migu(id, row),
      MusicSearchSource.qq => Future<ArtistDetail?>.value(null),
    };
  }

  /// 计算按名字兜底时的平台尝试顺序：原平台最先，其次用户首选顺序，最后补齐其余平台。
  static List<MusicSearchSource> fallbackOrderFor(
    MusicSearchSource origin, {
    List<MusicSearchSource>? preferredSources,
  }) {
    final ordered = <MusicSearchSource>[];
    void addIfSupported(MusicSearchSource source) {
      if (switchableSources.contains(source) && !ordered.contains(source)) {
        ordered.add(source);
      }
    }

    addIfSupported(origin);
    if (preferredSources != null) {
      for (final s in preferredSources) {
        addIfSupported(s);
      }
    }
    for (final s in switchableSources) {
      addIfSupported(s);
    }
    return ordered;
  }

  Future<ArtistDetail> _resolveByNameOrThrow(
    MusicSearchRow row, {
    List<MusicSearchSource>? preferredSources,
  }) async {
    final name = row.title.trim();
    if (name.isEmpty) throw const ArtistUnavailable();
    final order = fallbackOrderFor(
      row.source,
      preferredSources: preferredSources,
    );
    for (final candidate in order) {
      try {
        final hit = await findArtistOnSource(name, candidate);
        if (hit == null) continue;
        final merged = hit.cover.isEmpty && row.cover.isNotEmpty
            ? MusicSearchRow(
                kind: hit.kind,
                source: hit.source,
                id: hit.id,
                mid: hit.mid,
                title: hit.title.isEmpty ? name : hit.title,
                subtitle: hit.subtitle,
                cover: row.cover,
              )
            : hit;
        final detail = await _tryLoadDirect(merged);
        if (detail != null) return detail;
      } catch (_) {
        // 当前候选源查不到或接口异常，顺延尝试下一家。
      }
    }
    throw const ArtistUnavailable();
  }

  /// 在 [target] 上按名字找同一个歌手，找不到回 null。
  ///
  /// 每一家都先看大小写不敏感的全名相等，再退回搜索结果第一条合法条目 ——
  /// 搜索接口的「第一条」经常是同名翻唱或组合里的成员，精确匹配能挡掉多数
  /// 串号。整个解析不抛给调用方，[switchSource] 会统一译成 [ArtistUnavailable]。
  Future<MusicSearchRow?> findArtistOnSource(
    String artistName,
    MusicSearchSource target,
  ) async {
    final name = artistName.trim();
    if (name.isEmpty) return null;
    final finder = artistFinder;
    if (finder != null) return finder(name, target);
    switch (target) {
      case MusicSearchSource.netease:
        final d = await _getJson(
          Uri.parse(
            'https://music.163.com/api/search/get/web?s='
            '${Uri.encodeQueryComponent(name)}&type=100&limit=5',
          ),
          headers: const <String, String>{
            'Referer': 'https://music.163.com/',
            'Cookie': 'os=pc',
          },
        );
        final artists = _list(_map(d['result'])?['artists']);
        Object? chosen;
        for (final item in artists) {
          final m = _map(item);
          if (m == null || _int(m['id']) <= 0) continue;
          if (_str(m['name']).toLowerCase() == name.toLowerCase()) {
            chosen = m;
            break;
          }
        }
        chosen ??= artists
            .map(_map)
            .firstWhere(
              (m) => m != null && _int(m['id']) > 0,
              orElse: () => null,
            );
        final m = _map(chosen);
        if (m == null) return null;
        final id = _int(m['id']);
        if (id <= 0) return null;
        return MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.netease,
          id: id.toString(),
          title: _str(m['name']),
          cover: _secure(_str(m['picUrl'])),
        );

      case MusicSearchSource.qq:
        final d = await _getJson(
          Uri.parse(
            'https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg'
            '?is_xml=0&key=${Uri.encodeQueryComponent(name)}',
          ),
          headers: const <String, String>{'Referer': 'https://y.qq.com/'},
        );
        final data = _map(d['data']);
        final singer = _map(data?['singer']);
        final items = _list(singer?['itemlist'] ?? data?['itemlist']);
        Object? chosen;
        for (final item in items) {
          final m = _map(item);
          if (m == null || _str(m['mid']).isEmpty) continue;
          if (_str(m['name']).toLowerCase() == name.toLowerCase()) {
            chosen = m;
            break;
          }
        }
        chosen ??= items
            .map(_map)
            .firstWhere(
              (m) => m != null && _str(m['mid']).isNotEmpty,
              orElse: () => null,
            );
        final m = _map(chosen);
        if (m == null) return null;
        final mid = _str(m['mid']);
        if (mid.isEmpty) return null;
        return MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.qq,
          id: mid,
          mid: mid,
          title: _str(m['name']),
          cover: _secure(_str(m['pic'])),
        );

      case MusicSearchSource.kugou:
        final hit = await _kugouSingerByName(name);
        if (hit == null) return null;
        return MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.kugou,
          id: hit,
          title: name,
        );

      case MusicSearchSource.kuwo:
        final raw = await _getText(
          Uri.parse(
            'http://search.kuwo.cn/r.s?all=${Uri.encodeQueryComponent(name)}'
            '&ft=artist&itemset=web_2013&client=kt&pn=0&rn=5'
            '&rformat=json&encoding=utf8',
          ),
        );
        final rows = _list(_kuwoJson(raw)?['abslist']);
        Object? chosen;
        for (final item in rows) {
          final m = _map(item);
          if (m == null || _str(m['ARTISTID']).isEmpty) continue;
          if (_str(m['ARTIST']).toLowerCase() == name.toLowerCase()) {
            chosen = m;
            break;
          }
        }
        chosen ??= rows
            .map(_map)
            .firstWhere(
              (m) => m != null && _str(m['ARTISTID']).isNotEmpty,
              orElse: () => null,
            );
        final m = _map(chosen);
        if (m == null) return null;
        final id = _str(m['ARTISTID']);
        if (id.isEmpty) return null;
        return MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.kuwo,
          id: id,
          title: _str(m['ARTIST']),
          cover: _secure(
            _str(m['hts_img']).isEmpty ? _str(m['img']) : _str(m['hts_img']),
          ),
        );

      case MusicSearchSource.migu:
        return null;
    }
  }

  /// 原地把当前歌手换成 [target] 上的同名人：换源之后照常走 [load]。
  Future<ArtistDetail> switchSource(
    String artistName,
    MusicSearchSource target,
  ) async {
    final hit = await findArtistOnSource(artistName, target);
    if (hit == null) throw const ArtistUnavailable();
    final detail = await _tryLoadDirect(hit);
    if (detail == null) throw const ArtistUnavailable();
    return detail;
  }

  Future<ArtistDetail> _netease(String id, MusicSearchRow row) async {
    final d = await _getJson(
      Uri.parse(
        'https://music.163.com/api/artist/albums/$id?limit=$albumLimit',
      ),
      headers: const <String, String>{
        'Referer': 'https://music.163.com/',
        'Cookie': 'os=pc',
      },
    );
    final artist = d['artist'] is Map
        ? (d['artist'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final profile = ArtistProfile(
      id: id,
      source: MusicSearchSource.netease,
      name: _str(artist['name']).isEmpty ? row.title : _str(artist['name']),
      aliases: _alias(artist['alias']),
      cover: _secure(
        _str(artist['picUrl']).isEmpty ? row.cover : _str(artist['picUrl']),
      ),
      desc: _str(artist['briefDesc']),
      songCount: _int(artist['musicSize']),
      albumCount: _int(artist['albumSize']),
    );
    final albums = _neteaseAlbumsOf(d['hotAlbums']);
    final songs = await _songs(MusicSearchSource.netease, id, profile.name);
    final fallbackCover = profile.cover.isNotEmpty ? profile.cover : row.cover;
    final coveredSongs = [
      for (final s in songs)
        s.cover.isEmpty && fallbackCover.isNotEmpty
            ? s.copyWith(cover: fallbackCover)
            : s,
    ];
    final similar = await _similar(profile);
    return ArtistDetail(
      profile: profile,
      albums: albums,
      songs: coveredSongs,
      similarArtists: similar,
    );
  }

  /// 相似艺人：取不到就是空表，绝不影响歌手页主体加载。
  ///
  /// 这个方法刻意是公开的：网易云首屏还能顺手带上，QQ / 酷狗 / 酷我则在页面
  /// 里懒加载 —— 它们要先按名字静默找到对应的网易云歌手，不该拖慢首屏。
  /// 注入的 fetcher 优先；整条链路静默 catch，挂了不弹错、不重试。
  Future<List<SimilarArtist>> loadSimilar(ArtistProfile profile) async {
    final fetcher = similarFetcher;
    if (fetcher != null) {
      try {
        return await fetcher(profile).timeout(const Duration(seconds: 3));
      } catch (_) {
        return const <SimilarArtist>[];
      }
    }
    var id = '';
    if (profile.source == MusicSearchSource.netease && profile.id.isNotEmpty) {
      id = profile.id;
    } else {
      try {
        final hit = await findArtistOnSource(
          profile.name,
          MusicSearchSource.netease,
        ).timeout(const Duration(milliseconds: 2500));
        if (hit == null || !_isNumericId(hit.id)) {
          return const <SimilarArtist>[];
        }
        id = hit.id;
      } catch (_) {
        return const <SimilarArtist>[];
      }
    }
    if (id.isEmpty) return const <SimilarArtist>[];
    try {
      final json = await _getJson(
        Uri.parse(
          'https://music.163.com/api/simi/artist?id='
          '${Uri.encodeQueryComponent(id)}&limit=12',
        ),
        headers: const <String, String>{
          'Referer': 'https://music.163.com/',
          'Cookie': 'os=pc',
        },
      ).timeout(const Duration(seconds: 3));
      final raw = json['artists'];
      if (raw is! List) return const <SimilarArtist>[];
      return <SimilarArtist>[
        for (final item in raw)
          if (item is Map)
            SimilarArtist(
              id: _int(item['id']).toString(),
              name: _str(item['name']),
              cover: _secure(_str(item['picUrl'])),
              source: MusicSearchSource.netease.id,
            ),
      ];
    } catch (_) {
      return const <SimilarArtist>[];
    }
  }

  Future<List<SimilarArtist>> _similar(ArtistProfile profile) =>
      loadSimilar(profile);

  /// QQ：歌手只有 mid。档案用搜索行的名字/副标题/头像，曲目总数与列表来自
  /// `GetSingerSongList`，专辑来自 `GetAlbumList`（同 smartbox 之后那一步）。
  Future<ArtistDetail> _qq(String mid, MusicSearchRow row) async {
    final body = jsonEncode(<String, Object?>{
      'comm': <String, Object?>{'ct': '20', 'cv': '1602', 'uin': '0'},
      'req': <String, Object?>{
        'module': 'music.musichallAlbum.AlbumListServer',
        'method': 'GetAlbumList',
        'param': <String, Object?>{
          'singerMid': mid,
          'begin': 0,
          'num': albumLimit,
          'order': 1,
        },
      },
    });
    final enc = Uri.encodeComponent(body);
    final albumsJson = await _getJson(
      Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg?format=json&data=$enc'),
      headers: const <String, String>{'Referer': 'https://y.qq.com/'},
    );
    final list = (albumsJson['req'] is Map)
        ? (albumsJson['req'] as Map)['data']
        : null;
    final rawList = (list is Map) ? list['albumList'] : null;
    final albums = _qqAlbumsOf(rawList);
    // 专辑总数：GetAlbumList 的 data.total（取不到就按本页数，艺术家页自会
    // 靠续接把剩下的补齐，不会因为这里报了 12 就停）。
    final qqAlbumTotal = list is Map ? _int(list['total']) : 0;
    final client = QqMusicClient(client: _client);
    final fetcher = songFetcher;
    final (total, songs) = fetcher != null
        ? (
            0,
            await fetcher(
              MusicPlaylist(
                id: 0,
                mid: mid,
                name: row.title,
                source: MusicPlatform.qq,
                kind: 'artist',
              ),
            ),
          )
        : await client.singerSongs(mid, limit: 50);
    var cover = row.cover;
    if (cover.isNotEmpty) {
      cover = cover.replaceAll(RegExp(r'T001R\d+x\d+M000'), 'T001R800x800M000');
    } else if (mid.isNotEmpty) {
      cover = 'https://y.gtimg.cn/music/photo_new/T001R800x800M000$mid.jpg';
    }
    final profile = ArtistProfile(
      id: mid,
      source: MusicSearchSource.qq,
      name: row.title,
      aliases: row.subtitle,
      cover: cover,
      songCount: fetcher != null ? songs.length : total,
      albumCount: qqAlbumTotal > 0 ? qqAlbumTotal : albums.length,
    );
    final fallbackCover = profile.cover.isNotEmpty ? profile.cover : row.cover;
    final coveredSongs = [
      for (final s in songs)
        s.cover.isEmpty && fallbackCover.isNotEmpty
            ? s.copyWith(cover: fallbackCover)
            : s,
    ];
    return ArtistDetail(profile: profile, albums: albums, songs: coveredSongs);
  }

  /// 咪咕原创歌手页：`resourceinfo.do?resourceType=2002` 拿档案，
  /// `singer/song/v1.0` 拿热门曲目，`search_all.do` 按名字搜专辑。
  ///
  /// 三只口都匿名可用；档案与曲目都空时返回 null，让 [load] 走跨源兜底。
  Future<ArtistDetail?> _migu(String id, MusicSearchRow row) async {
    const miguUa = <String, String>{HttpHeaders.userAgentHeader: 'Android_migu'};
    final results = await Future.wait([
      _getJson(
        Uri.parse(
          'https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/resourceinfo.do'
          '?needSimple=00&resourceId=$id&resourceType=2002',
        ),
        headers: miguUa,
      ),
      _getJson(
        Uri.parse(
          'https://app.c.nf.migu.cn/MIGUM3.0/resource/singer/song/v1.0'
          '?singerId=$id&pageNo=1&pageSize=50',
        ),
        headers: miguUa,
      ),
    ]);
    final info = parseMiguArtistProfile(results[0], row: row);
    final songs = parseMiguArtistSongs(results[1]);
    if (info.name.isEmpty && songs.isEmpty) return null;

    List<ArtistAlbum> albums = const <ArtistAlbum>[];
    final name = info.name.isNotEmpty ? info.name : row.title;
    if (name.isNotEmpty) {
      try {
        final albumJson = await _getJson(
          Uri.parse(
            'https://pd.musicapp.migu.cn/MIGUM3.0/v1.0/content/search_all.do'
            '?text=${Uri.encodeQueryComponent(name)}&pageNo=1&pageSize=$albumLimit'
            '&searchSwitch=${Uri.encodeQueryComponent('{"album":1}')}',
          ),
          headers: miguUa,
        );
        albums = parseMiguArtistAlbums(albumJson, name: name);
      } catch (_) {
        // 专辑口挂了不影响档案与曲目。
      }
    }
    final fallbackCover = info.cover.isNotEmpty ? info.cover : row.cover;
    final coveredSongs = [
      for (final s in songs)
        s.cover.isEmpty && fallbackCover.isNotEmpty
            ? s.copyWith(cover: fallbackCover)
            : s,
    ];
    return ArtistDetail(
      profile: ArtistProfile(
        id: id,
        source: MusicSearchSource.migu,
        name: name,
        cover: info.cover,
        desc: info.desc,
        songCount: songs.length,
        albumCount: albums.length,
      ),
      albums: albums,
      songs: coveredSongs,
    );
  }

  /// 酷我：三只 JS 字面量口 —— `artistinfo` 档案、`artist2music` 曲目、
  /// `albumlist` 专辑。都匿名可用；歌手不再回落酷狗（同名错人风险）。
  Future<ArtistDetail> _kuwo(String id, MusicSearchRow row) async {
    final infoRaw = await _getText(
      Uri.parse(
        'http://search.kuwo.cn/r.s?stype=artistinfo&artistid=$id'
        '&encoding=utf8&vipver=MUSIC_9.1.0',
      ),
    );
    final info = _kuwoJson(infoRaw) ?? const <String, dynamic>{};
    final name = _str(info['name']).isEmpty
        ? (_str(info['artist']).isEmpty ? row.title : _str(info['artist']))
        : _str(info['name']);
    final pic = _str(info['pic']);
    var cover = '';
    if (pic.isNotEmpty) {
      final full = pic.startsWith('http')
          ? pic
          : 'https://img2.kuwo.cn/star/starheads/$pic';
      cover = _secure(full)
          .replaceAll(RegExp(r'/starheads/\d+/'), '/starheads/1000/');
    }
    if (cover.isEmpty && row.cover.isNotEmpty) {
      cover = _secure(row.cover)
          .replaceAll(RegExp(r'/starheads/\d+/'), '/starheads/1000/');
    }
    final albumRaw = await _getText(
      Uri.parse(
        'http://search.kuwo.cn/r.s?stype=albumlist&artistid=$id&pn=0'
        '&rn=$albumLimit&encoding=utf8&vipver=MUSIC_9.1.0',
      ),
    );
    final albumRoot = _kuwoJson(albumRaw);
    final albums = _kuwoAlbumsOf(albumRoot?['albumlist']);
    final loader = songFetcher;
    final songs = loader != null
        ? await loader(
            MusicPlaylist(
              id: int.tryParse(id) ?? 0,
              name: name,
              source: MusicPlatform.kuwo,
              kind: 'artist',
            ),
          )
        : await KuwoMusicClient(client: _client).songsPage(
            MusicPlaylist(
              id: int.tryParse(id) ?? 0,
              name: name,
              source: MusicPlatform.kuwo,
              kind: 'artist',
            ),
            offset: 0,
            limit: 50,
          );
    // 酷我 artistinfo 给的是 musicnum（如 '1705'），不是 songnum；
    // 老数据 / 别家同名口才用 songnum，最后拿已到手的曲目数兜底。
    var songCount = _int(info['musicnum']);
    if (songCount <= 0) songCount = _int(info['songnum']);
    if (songCount <= 0) songCount = songs.length;
    final profile = ArtistProfile(
      id: id,
      source: MusicSearchSource.kuwo,
      name: name,
      aliases: _str(info['aartist']),
      cover: cover,
      desc: _str(info['desc']),
      songCount: songCount,
      albumCount: _int(info['albumnum']),
    );
    final fallbackCover = profile.cover.isNotEmpty ? profile.cover : row.cover;
    final coveredSongs = [
      for (final s in songs)
        s.cover.isEmpty && fallbackCover.isNotEmpty
            ? s.copyWith(cover: fallbackCover)
            : s,
    ];
    return ArtistDetail(profile: profile, albums: albums, songs: coveredSongs);
  }

  Future<ArtistDetail> _kugou(String id, MusicSearchRow row) async {
    final info = await _getJson(
      Uri.parse('http://mobilecdn.kugou.com/api/v3/singer/info?singerid=$id'),
    );
    final d = info['data'] is Map
        ? (info['data'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final profile = ArtistProfile(
      id: id,
      source: MusicSearchSource.kugou,
      name: _str(d['singername']).isEmpty ? row.title : _str(d['singername']),
      aliases: _str(d['alias']),
      cover: _secure(_kugouSingerCover(_str(d['imgurl']), row.cover)),
      desc: _str(d['profile']),
      songCount: _int(d['songcount']),
      albumCount: _int(d['albumcount']),
    );
    final albumsJson = await _getJson(
      Uri.parse(
        'http://mobilecdn.kugou.com/api/v3/singer/album?singerid=$id'
        '&page=1&pagesize=$albumLimit',
      ),
    );
    final data = albumsJson['data'] is Map
        ? (albumsJson['data'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final albums = _kugouAlbumsOf(data['info']);
    final songs = await _songs(MusicSearchSource.kugou, id, profile.name);
    final fallbackCover = profile.cover.isNotEmpty ? profile.cover : row.cover;
    final coveredSongs = [
      for (final s in songs)
        s.cover.isEmpty && fallbackCover.isNotEmpty
            ? s.copyWith(cover: fallbackCover)
            : s,
    ];
    return ArtistDetail(profile: profile, albums: albums, songs: coveredSongs);
  }

  Future<List<MusicSong>> _songs(
    MusicSearchSource source,
    String id,
    String name,
  ) async {
    final platform = source.platform;
    if (platform == null) return const <MusicSong>[];
    final playlist = MusicPlaylist(
      id: int.tryParse(id) ?? 0,
      name: name,
      source: platform,
      kind: 'artist',
    );
    final fetch = songFetcher ?? MusicFeed.songsOf;
    return fetch(playlist);
  }

  /// 按名字在酷狗找人：先看精确同名，再退回第一条合法 singerid。
  Future<String?> _kugouSingerByName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final d = await _getJson(
      Uri.parse(
        'http://mobilecdn.kugou.com/api/v3/search/singer?keyword='
        '${Uri.encodeQueryComponent(trimmed)}&page=1&pagesize=5',
      ),
    );
    final data = _map(d['data']);
    final rows = _list(data?['info'] ?? d['data']);
    String? first;
    for (final item in rows) {
      final m = _map(item);
      if (m == null) continue;
      final id = _int(m['singerid']);
      if (id <= 0) continue;
      final display = _str(m['singername']);
      if (display.toLowerCase() == trimmed.toLowerCase()) return id.toString();
      first ??= id.toString();
    }
    return first;
  }

  Future<String> _getText(Uri uri) async {
    final req = await _client.getUrl(uri);
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    final res = await req.close().timeout(const Duration(seconds: 10));
    final body = await res.transform(const Utf8Decoder(allowMalformed: true)).join();
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException('HTTP ${res.statusCode}', uri: uri);
    }
    return body;
  }

  /// 酷我这几只口回的是单引号 JS 字面量，转成 JSON 再读。
  static Map<String, dynamic>? _kuwoJson(String body) {
    final cleaned = body.replaceAll("'", '"');
    try {
      final decoded = json.decode(cleaned);
      return decoded is Map ? decoded.cast<String, dynamic>() : null;
    } on FormatException {
      return null;
    }
  }

  static String _secureKuo(String url) => secureImageUrl(url);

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

  static String _kugouSingerCover(String raw, String fallback) {
    if (raw.isEmpty) return fallback;
    if (raw.contains('{size}')) return raw.replaceAll('{size}', '1024');
    return raw.replaceAll(RegExp(r'/softhead/\d+/'), '/softhead/1024/');
  }

  static String _dateOf(int millis) {
    if (millis <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(millis);
    final mm = d.month.toString().padLeft(2, '0');
    final dd = d.day.toString().padLeft(2, '0');
    return '${d.year}.$mm.$dd';
  }

  static String _alias(Object? raw) {
    if (raw is List) {
      return [
        for (final a in raw)
          if (_str(a).isNotEmpty) _str(a),
      ].join(' / ');
    }
    return '';
  }

  static String _secure(String url) => secureImageUrl(url);

  static String _str(Object? v) => v == null ? '' : v.toString().trim();

  static int _int(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(_str(v)) ?? 0;
  }

  static List<Object?> _list(Object? v) => v is List ? v : const <Object?>[];

  static Map<String, Object?>? _map(Object? v) {
    if (v is Map<String, Object?>) return v;
    if (v is Map) {
      return v.map((k, value) => MapEntry(k.toString(), value));
    }
    return null;
  }
}
