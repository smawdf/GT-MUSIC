import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:kugou_api/kugou_api.dart' as kg;

import 'kugou_sign.dart';
import 'music_feed.dart';
import 'music_platform.dart';
import 'music_quality.dart';
import 'source.dart';

/// 酷狗的公开移动端接口（匿名可用，实测 2026-10-30）。
///
/// 和 QQ 相比它好在**自己就放匿名直链**：拿到 hash 之后
/// getSongInfo.php?cmd=playInfo 直接回一个 sharefs 域下的 mp3，不需要登录也
/// 不需要跨源代播（见 [resolveKugouRid]）。所以酷狗是三个平台里播放最稳的。
///
/// 榜单与歌单也是两套 id 空间（rankid / specialid），同 QQ 一样靠
/// [MusicPlaylist.kind] 分流。
class KugouMusicClient implements MusicClient {
  KugouMusicClient({
    HttpClient? client,
    this.getter,
    this.cookie,
    this.dailySongs,
    this.timeout = const Duration(seconds: 8),
    this.songLimit = 40,
    this.playlistLimit = 12,
    this.toplistLimit = 8,
    this.homeSongLimit = 12,
    this.coverLimit = 16,
  }) : _client = client ?? HttpClient();

  final KugouGetter? getter;
  final HttpClient _client;
  final Duration timeout;

  /// 登录态（token=…; userid=…）。有它首页那段「每日推荐」才是给这个账号的
  /// 30 首；没有就退回匿名 TOP500（见 [news]）。
  final String? cookie;

  /// 每日推荐的出口，默认走 kugou_api（签名/加密由它负责）；单测注入固定曲目。
  final KugouDailySongs? dailySongs;

  final int songLimit;
  final int playlistLimit;
  final int toplistLimit;
  final int homeSongLimit;

  /// 一张表最多补几次封面。补封面要按 albumid 一首一请求，40 首全补等于把
  /// 打开列表的时间乘 40 —— 所以宁可让后几首显示占位封面，也不拖慢整页。
  final int coverLimit;

  static const String _cdn = 'http://mobilecdn.kugou.com';

  /// 签名口（`special/info_v2`、`special/song_v2`）的域名。
  static const String _mobiles = 'https://mobiles.kugou.com';

  /// TOP500 的 rankid。首页「推荐」用它，和 QQ 取热歌榜是同一个思路：
  /// 拿平台自己排好的序，不替它编。
  static const int kTopRankId = 8888;

  @override
  MusicPlatform get platform => MusicPlatform.kugou;

  /// 首页「每日推荐」这一段。
  ///
  /// 有登录态先打 everyday_song_recommend（实测 2026-11-06：带真 token 回 30 首，
  /// 每首都带 trans_param.union_cover，所以不用再补封面）；它挂了（token 过期、
  /// 频控、网络抖动）就退回匿名 TOP500 —— 这一段宁可给热歌，也不要空着。
  @override
  Future<List<MusicSong>> news() async {
    final auth = kugouAuthOf(cookie);
    if (auth != null) {
      try {
        final songs = await (dailySongs ?? _fetchDailySongs)(
          auth.token,
          auth.userid,
        );
        if (songs.isNotEmpty) return songs;
      } catch (_) {
        // 掉回匿名榜。
      }
    }
    final songs = await _rankSongs(kTopRankId, limit: homeSongLimit);
    return _withCovers(songs);
  }

  Future<List<MusicSong>> _fetchDailySongs(String token, int userid) async {
    final api = kg.KuGouApi(token: token, userid: userid);
    try {
      final raw = await api.client.post<Map<String, dynamic>>(
        '/everyday_song_recommend',
        body: <String, dynamic>{'platform': 'android', 'userid': userid},
        router: 'everydayrec.service.kugou.com',
        encryptType: kg.EncryptType.android,
      );
      return parseKugouDailySongs(raw);
    } finally {
      api.dispose();
    }
  }

  @override
  Future<List<MusicPlaylist>> playlists({String? cat}) async {
    // 酷狗没有公开匿名的「分类歌单」口（plist/list 被 WAF 拒、plist/index 不吃
    // categoryid/tagid，实测 2026-11-08）。发现页分类改用「按分类名搜歌单」近似：
    // api/v3/search/special?keyword=华语，返回的确实是华语相关歌单。搜不到再回落
    // 到精选歌单，别让这一家整段空着。
    final name = (cat ?? '').trim();
    if (name.isNotEmpty && name != '全部') {
      try {
        final json = await _getJson(
          Uri.parse(
            'http://mobilecdn.kugou.com/api/v3/search/special'
            '?keyword=${Uri.encodeQueryComponent(name)}'
            '&page=1&pagesize=$playlistLimit&showtype=1',
          ),
        );
        final rows = parseSpecialSearchPlaylists(json, limit: playlistLimit);
        if (rows.isNotEmpty) return rows;
      } catch (_) {
        // 落到精选歌单
      }
    }
    // 注意这个口子的形状：路径本身就是 plist/index&json=true（不是一个正经
    // 的 query），换个写法会 404。实测 2026-10-30。
    final json = await _getJson(
      Uri.parse('http://m.kugou.com/plist/index&json=true'),
    );
    return parsePlaylists(json, limit: playlistLimit);
  }

  @override
  Future<List<MusicPlaylist>> toplists() async {
    final json = await _getJson(
      Uri.parse(
        '$_cdn/api/v3/rank/list?apiver=3&plat=0&channel=0'
        '&page=1&pagesize=$toplistLimit',
      ),
    );
    return parseToplists(json, limit: toplistLimit);
  }

  @override
  Future<List<MusicSong>> songs(MusicPlaylist playlist) async {
    final songs = switch (playlist.kind) {
      // 搜索页的专辑/歌手行：id 是 albumid / singerid，和歌单/榜单是三套空间。
      'album' => await _albumSongs(playlist.id),
      'artist' => await _artistSongs(playlist.id),
      _ =>
        playlist.isToplist
            ? await _rankSongs(playlist.id)
            : await _playlistSongs(playlist.id),
    };
    return _withCovers(songs);
  }

  /// 艺术家页的「加载更多」：酷狗按页翻，[offset] 折成页码。
  @override
  Future<List<MusicSong>> songsPage(
    MusicPlaylist playlist, {
    required int offset,
    int limit = 50,
    String order = 'hot',
  }) async {
    if (playlist.kind == 'artist') {
      final songs = await _artistSongs(
        playlist.id,
        page: (offset ~/ songLimit) + 1,
        sortType: order == 'time' ? 1 : 2,
      );
      return _withCovers(songs);
    }
    if (playlist.kind == 'playlist' ||
        playlist.kind == 'special' ||
        playlist.kind.isEmpty) {
      final songs = await _playlistSongs(playlist.id, offset: offset);
      return _withCovers(songs);
    }
    if (playlist.kind == 'toplist') {
      final songs = await _rankSongs(playlist.id, offset: offset, limit: limit);
      return _withCovers(songs);
    }
    if (playlist.kind == 'album') {
      final songs = await _albumSongs(
        playlist.id,
        page: (offset ~/ songLimit) + 1,
      );
      return _withCovers(songs);
    }
    return const <MusicSong>[];
  }

  @override
  void close() => _client.close(force: true);

  Future<List<MusicSong>> _rankSongs(
    int rankId, {
    int offset = 0,
    int? limit,
  }) async {
    final num = limit ?? songLimit;
    return _songPage(offset, num, (page) => _getJson(
      Uri.parse(
        '$_cdn/api/v3/rank/song?rankid=$rankId&page=$page&pagesize=$num'
        '&plat=0&channel=0&apiver=3',
      ),
    ));
  }

  // 接口偏移按原始行计算。先跨过与首包重叠的行，再过滤缺少 hash 的曲目。
  Future<MusicSongPage> _songPage(
    int offset,
    int size,
    Future<Object?> Function(int page) fetch,
  ) async {
    // 防止源站反复返回同一页无效数据，保留失败状态供用户重试。
    for (var attempt = 0; attempt < 8; attempt++) {
      final page = offset ~/ size + 1;
      final data = _songData(await fetch(page));
      final rows = _list(data['info']);
      final total = _int(data['total']);
      final next = (page - 1) * size + rows.length;
      if (next <= offset) {
        if (total > offset) throw const MusicFeedException('酷狗曲目分页不完整');
        return MusicSongPage(const [], nextOffset: offset, hasMore: false);
      }
      final songs = _parseSongRows(rows.skip(offset % size));
      final more = total > 0 ? next < total : rows.length >= size;
      if (songs.isNotEmpty || !more) {
        return MusicSongPage(songs, nextOffset: next, hasMore: more);
      }
      offset = next;
    }
    throw const MusicFeedException('酷狗连续返回无效曲目');
  }

  Map<String, Object?> _songData(Object? json) {
    final root = _map(json);
    final data = _map(root?['data']);
    if (root == null || (root.containsKey('status') && _int(root['status']) != 1) ||
        _int(root['errcode']) != 0 || data == null || data['info'] is! List) {
      throw const MusicFeedException('酷狗未返回有效曲目列表');
    }
    return data;
  }

  /// 一张酷狗专辑的曲目：`api/v3/album/song?albumid=`（实测 2026-11-03，
  /// 必须 http —— https 的证书跟 mobilecdn 的域名对不上，握手直接失败）。
  Future<List<MusicSong>> _albumSongs(int albumId, {int page = 1}) async {
    final json = await _getJson(
      Uri.parse(
        '$_cdn/api/v3/album/song?albumid=$albumId&page=$page'
        '&pagesize=$songLimit&version=9108',
      ),
    );
    final songs = parseRankSongs(json);
    final albumCover = 'https://imge.kugou.com/soft/collection/$albumId.jpg';
    return [
      for (final s in songs)
        s.cover.isNotEmpty ? s : s.copyWith(cover: albumCover),
    ];
  }

  /// 一位酷狗歌手的热曲：`api/v3/singer/song?singerid=`。
  ///
  /// data.info[] 与 rank/song 同形，所以共用 [parseRankSongs] —— 里面的
  /// [kugouSongOf] 已经会用 filename 拆「歌手 - 歌名」兜底。
  /// 酷狗歌手曲目：sortType 2 = 热度（默认），1 = 发布时间。
  Future<List<MusicSong>> _artistSongs(
    int artistId, {
    int page = 1,
    int sortType = 2,
  }) async {
    final json = await _getJson(
      Uri.parse(
        '$_cdn/api/v3/singer/song?singerid=$artistId&page=$page'
        '&pagesize=$songLimit&sorttype=$sortType&version=9108',
      ),
    );
    return parseRankSongs(json);
  }

  Future<Object?> _specialSongs(int specialId, {int page = 1}) =>
      _getJson(
      Uri.parse(
        '$_cdn/api/v3/special/song?specialid=$specialId&page=$page'
        '&pagesize=$songLimit&plat=0&channel=0&apiver=3'
        '&area_code=1&version=8000',
      ),
    );

  /// 一张歌单的曲目：先走签名口（能翻页、给全区歌单），失败就退回老口子。
  ///
  /// 签名口是 `mobiles.kugou.com/api/v5/special/song_v2`，参数要按
  /// [kugouSignedQuery] 那套排序签名；它对同一 IP 有频率控制（实测会回
  /// `errcode 20028 您操作太频繁了`），所以这里**必须**有回退：老口子
  /// `mobilecdn/api/v3/special/song` 不需要签名，而且它**也认 `page`**
  /// （实测 2026-11-05：417 首的歌单 page=1/2/3/10 各 40 首、page=11 回 17 首、
  /// page=12 回空，data.total=417），翻页靠它兜底就够，不会原地打转。
  Future<MusicSongPage> _playlistSongs(int specialId, {int offset = 0}) =>
      _songPage(offset, songLimit, (page) async {
        try {
          final json = await _specialSongsSigned(specialId, page: page);
          if (_list(_songData(json)['info']).isNotEmpty) return json;
        } catch (_) {
          // 频控或签名接口异常时再走旧接口。
        }
        return _specialSongs(specialId, page: page);
      });

  /// 签名口的歌单曲目（`special/song_v2`）。
  ///
  /// clienttime / mid / uuid 三个参数只是「换一串参数」用的，按毫秒时间戳
  /// 现取；真正决定能不能过的是 signature。
  Future<Object?> _specialSongsSigned(
    int specialId, {
    int page = 1,
    int? limit,
  }) async {
    final int num = limit ?? songLimit;
    final String now = DateTime.now().millisecondsSinceEpoch.toString();
    final String query =
        'appid=1058&global_specialid=$specialId&specialid=0&plat=0'
        '&version=8000&page=$page&pagesize=$num&srcappid=2919'
        '&clientver=20000&clienttime=$now&mid=$now&uuid=$now&dfid=-';
    final json = await _getJson(
      Uri.parse('$_mobiles/api/v5/special/song_v2?${kugouSignedQuery(query)}'),
      headers: <String, String>{
        'mid': now,
        'dfid': '-',
        'clienttime': now,
        'Referer': 'https://m3ws.kugou.com/share/index.php',
        HttpHeaders.userAgentHeader: _iosUa,
      },
    );
    return json;
  }

  /// 补歌曲封面：albumid → imge.kugou.com 的图。
  ///
  /// 榜单/歌单的响应里只有 album_id，没有封面 URL；封面得单独问 album/info。
  /// 做成静态缓存是因为同一张专辑的歌常常连着出现，第二次问就是本地命中。
  Future<List<MusicSong>> _withCovers(List<MusicSong> songs) async {
    if (songs.isEmpty) return songs;
    final need = <int>[];
    for (final s in songs) {
      if (s.cover.isNotEmpty || s.albumId <= 0) continue;
      if (!_covers.containsKey(s.albumId) && !need.contains(s.albumId)) {
        need.add(s.albumId);
      }
      if (need.length >= 100) break;
    }
    if (need.isNotEmpty) {
      await Future.wait([for (final id in need) _fetchCover(id)]);
    }
    final result = [
      for (final s in songs)
        s.cover.isNotEmpty || s.albumId <= 0
            ? s
            : s.copyWith(
                cover:
                    _covers[s.albumId] ??
                    (s.albumId > 0
                        ? 'https://imge.kugou.com/soft/collection/${s.albumId}.jpg'
                        : ''),
              ),
    ];
    return songs is MusicSongPage
        ? MusicSongPage(result, nextOffset: songs.nextOffset, hasMore: songs.hasMore)
        : result;
  }

  static final Map<int, String> _covers = <int, String>{};

  /// 单测要可复现，所以留一个清缓存的钩子。
  static void clearCoverCache() => _covers.clear();

  Future<void> _fetchCover(int albumId) async {
    try {
      final json = await _getJson(
        Uri.parse(
          '$_cdn/api/v3/album/info?albumid=$albumId&plat=0&channel=0&apiver=3',
        ),
      );
      final data = _map(_map(json)?['data']);
      final url = kugouCover(_str(data?['imgurl']));
      if (url.isNotEmpty) _covers[albumId] = url;
    } catch (_) {
      // 封面是装饰：拿不到就让 UI 画占位，不因为这一个小请求把整页弄挂。
    }
  }

  Future<Object?> _getJson(Uri uri, {Map<String, String>? headers}) async {
    final text = await _getText(uri, headers);
    // 带 with_res_tag=1 的响应会包一层 <!--KG_TAG_RES_START--> 注释，我们不
    // 带那个参数，但历史上有过服务器单方面加上去的情况，所以先剥一层。
    final clean = text.trim().replaceAll(
      RegExp(r'^<!--.*?-->', dotAll: true),
      '',
    );
    try {
      return jsonDecode(clean);
    } on FormatException catch (e) {
      throw MusicFeedException('酷狗返回的不是 JSON：$e');
    }
  }

  Future<String> _getText(Uri uri, [Map<String, String>? headers]) async {
    final Map<String, String> h = headers ?? _headers;
    final KugouGetter? g = getter;
    if (g != null) return g(uri, h);
    final req = await _client.getUrl(uri).timeout(timeout);
    for (final e in h.entries) {
      req.headers.set(e.key, e.value);
    }
    final resp = await req.close().timeout(timeout);
    final body = await resp
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(timeout);
    if (resp.statusCode != HttpStatus.ok) {
      final int code = resp.statusCode;
      throw MusicFeedException('酷狗 HTTP $code');
    }
    return body;
  }

  static const Map<String, String> _headers = <String, String>{
    HttpHeaders.userAgentHeader: _ua,
  };

  static const String _ua = _kgUa;
}

/// 签名口要求 iPhone 的 UA + `m3ws.kugou.com` 的 Referer，配安卓 UA 会回空表。
const String _iosUa =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 11_0 like Mac OS X) '
    'AppleWebKit/604.1.38 (KHTML, like Gecko) Version/11.0 '
    'Mobile/15A372 Safari/604.1';

const String _kgUa =
    'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

/// 可注入的 HTTP 出口（返回响应体原文）。
typedef KugouGetter = Future<String> Function(
  Uri uri,
  Map<String, String> headers,
);

/// 每日推荐的出口：给登录态，回曲目。单测注入假实现，生产走 kugou_api。
typedef KugouDailySongs = Future<List<MusicSong>> Function(
  String token,
  int userid,
);

// ── 纯解析 ───────────────────────────────────────────────────────────────

/// 榜单索引 → 榜单列表。字段：data.info[{rankid, rankname, imgurl, intro}]。
List<MusicPlaylist> parseToplists(Object? json, {int limit = 8}) {
  final data = _map(_map(json)?['data']);
  final out = <MusicPlaylist>[];
  for (final raw in _list(data?['info'])) {
    final m = _map(raw);
    if (m == null) continue;
    final id = _int(m['rankid']);
    final name = _str(m['rankname']);
    if (id <= 0 || name.isEmpty) continue;
    out.add(
      MusicPlaylist(
        id: id,
        name: name,
        cover: kugouCover(_str(m['imgurl'])),
        desc: _str(m['intro']),
        tag: '酷狗榜单',
        source: MusicPlatform.kugou,
        kind: 'toplist',
      ),
    );
    if (out.length >= limit) break;
  }
  return out;
}

/// 从 token=…; userid=… 里取登录态；缺一段就是没登录。
({String token, int userid})? kugouAuthOf(String? cookie) {
  if (cookie == null || cookie.trim().isEmpty) return null;
  String token = '';
  int userid = 0;
  for (final part in cookie.split(';')) {
    final i = part.indexOf('=');
    if (i <= 0) continue;
    final k = part.substring(0, i).trim();
    final v = part.substring(i + 1).trim();
    if (k == 'token') token = v;
    if (k == 'userid') userid = int.tryParse(v) ?? 0;
  }
  if (token.isEmpty || userid <= 0) return null;
  return (token: token, userid: userid);
}

/// 每日推荐 → 歌曲。字段和榜单那套不同：songname / author_name / album_name /
/// time_length（秒），封面只在 trans_param.union_cover，档位是 hash_flac /
/// hash_320 而不是 sqhash / 320hash。
List<MusicSong> parseKugouDailySongs(Object? json, {int limit = 40}) {
  final data = _map(_map(json)?['data']);
  final out = <MusicSong>[];
  for (final raw in _list(data?['song_list'])) {
    final m = _map(raw);
    if (m == null) continue;
    final hash = _str(m['hash']);
    if (hash.isEmpty) continue;
    var title = _str(m['songname']);
    if (title.isEmpty) {
      final parts = _str(m['filename']).split(' - ');
      title = parts.length > 1 ? parts.last.trim() : _str(m['filename']);
    }
    if (title.isEmpty) continue;
    final albumAudioId = _int(m['album_audio_id']);
    out.add(
      MusicSong(
        id: albumAudioId > 0 ? albumAudioId : _int(m['songid']),
        name: title,
        artist: _str(m['author_name']),
        album: _str(m['album_name']),
        seconds: _int(m['time_length']),
        source: MusicPlatform.kugou,
        rid: kugouRid(hash),
        albumId: _int(m['album_id']),
        cover: kugouCover(_dailyCoverOf(m)),
        quality: _dailyQualityOf(m),
      ),
    );
    if (out.length >= limit) break;
  }
  return out;
}

String _dailyCoverOf(Map<String, Object?> m) {
  final tp = _map(m['trans_param']);
  final union = _str(tp?['union_cover']);
  return union.isNotEmpty ? union : _str(m['sizable_cover']);
}

String _dailyQualityOf(Map<String, Object?> m) {
  if (_str(m['hash_flac']).isNotEmpty) return '无损';
  if (_str(m['hash_320']).isNotEmpty) return '320K';
  return '128K';
}

/// 榜单/歌单曲目 → 歌曲。两个接口的形状一致，所以共用一个解析器。
///
/// filename 是「歌手 - 歌名」，但歌手字段 authors 也有 —— 优先用 authors，
/// 拼空时才拆 filename（有些翻唱/合辑的 authors 是空的）。
List<MusicSong> parseRankSongs(Object? json) {
  final data = _map(_map(json)?['data']);
  return _parseSongRows(_list(data?['info']));
}

List<MusicSong> _parseSongRows(Iterable<Object?> rows) {
  final out = <MusicSong>[];
  for (final raw in rows) {
    final m = _map(raw);
    if (m == null) continue;
    final song = kugouSongOf(m);
    if (song != null) out.add(song);
  }
  return out;
}

/// 精选歌单（首页卡片）→ 歌单列表。字段在 plist.list.info[] 里。
List<MusicPlaylist> parsePlaylists(Object? json, {int limit = 12}) {
  final plist = _map(_map(json)?['plist']);
  final list = _map(plist?['list']);
  final out = <MusicPlaylist>[];
  for (final raw in _list(list?['info'])) {
    final m = _map(raw);
    if (m == null) continue;
    final id = _int(m['specialid']);
    if (id <= 0) continue;
    // 卡片有自己的封面：imgurl 形如 .../custom/{size}/20210819/xxx.jpg，
    // 换上 240 档即可。曾经这里误以为「没有专用封面字段」，首页那排歌单
    // 全是占位音符（2026-11-06 修）。
    final firstAlbum = _list(m['songs']).isEmpty
        ? 0
        : _int(_map(_list(m['songs']).first)?['album_id']);
    final count = _int(m['songcount']);
    final playCount = _int(m['playcount']);
    out.add(
      MusicPlaylist(
        id: id,
        name: _str(m['specialname']).isEmpty
            ? '酷狗精选 $id'
            : _str(m['specialname']),
        albumId: firstAlbum,
        trackCount: count,
        playCount: playCount,
        cover: kugouCover(_str(m['imgurl'])),
        tag: '酷狗歌单',
        desc: playCount > 0 ? '听过 $playCount 次' : '',
        source: MusicPlatform.kugou,
        kind: 'playlist',
      ),
    );
    if (out.length >= limit) break;
  }
  return out;
}

/// 「按分类名搜歌单」→ 歌单列表。字段在 data.info[]，与 plist/index 的 info 同形。
///
/// 用于发现页分类（酷狗没有公开的匿名分类口，见 [KugouMusicClient.playlists]）。
List<MusicPlaylist> parseSpecialSearchPlaylists(
  Object? json, {
  int limit = 12,
}) {
  final data = _map(_map(json)?['data']);
  final out = <MusicPlaylist>[];
  for (final raw in _list(data?['info'])) {
    final m = _map(raw);
    if (m == null) continue;
    final id = _int(m['specialid']);
    final name = _str(m['specialname']);
    if (id <= 0 || name.isEmpty) continue;
    final count = _int(m['songcount']);
    final playCount = _int(m['playcount']);
    out.add(
      MusicPlaylist(
        id: id,
        name: name,
        trackCount: count,
        playCount: playCount,
        cover: kugouCover(_str(m['imgurl'])),
        tag: '酷狗歌单',
        desc: playCount > 0 ? '听过 $playCount 次' : '',
        source: MusicPlatform.kugou,
        kind: 'playlist',
      ),
    );
    if (out.length >= limit) break;
  }
  return out;
}

/// 一条酷狗曲目（rank/song 与 special/song 通用）。
MusicSong? kugouSongOf(Map<String, Object?> m) {
  final hash = _str(m['hash']);
  if (hash.isEmpty) return null;
  final raw = _str(m['filename']);
  final name0 = _str(m['songname']);
  var artist = _singerOf(m['authors']);
  var title = name0;
  if (raw.isNotEmpty) {
    final parts = raw.split(' - ');
    final rawArtist = parts.length > 1 ? parts.first.trim() : '';
    final rawTitle = parts.length > 1 ? parts.last.trim() : raw.trim();
    if (artist.isEmpty) artist = rawArtist;
    if (title.isEmpty) title = rawTitle;
  }
  if (title.isEmpty) return null;
  // timelen 是毫秒；个别接口给 duration（秒）。两个都认。
  var seconds = _int(m['timelen']);
  if (seconds > 0) {
    seconds = (seconds / 1000).round();
  } else {
    seconds = _int(m['duration']);
  }
  var cover = '';
  final tp = m['trans_param'];
  if (tp is Map) {
    final union = _str(tp['union_cover']);
    if (union.isNotEmpty) {
      cover = secureImageUrl(union.replaceAll('{size}', '400'));
    }
  }
  if (cover.isEmpty) {
    final img = _str(m['imgurl']);
    if (img.isNotEmpty) {
      cover = secureImageUrl(img.replaceAll('{size}', '400'));
    }
  }
  final albumId = _int(m['album_id']);
  return MusicSong(
    id: _int(m['audio_id']),
    name: title,
    artist: artist,
    album: _str(m['album_name']),
    cover: cover,
    seconds: seconds,
    source: MusicPlatform.kugou,
    rid: kugouRid(hash),
    albumId: albumId,
    quality: kugouQualityOf(m),
  );
}

/// 一首歌源站报的档位：`sqhash` 在就是无损，`320hash` 在就是 320K，
/// 否则按 128K。和 `lib/music_search.dart` 里搜出来的那套规则一致 ——
/// 同一首歌从搜索进和从歌单进，档位牌不该给出两个答案。
String kugouQualityOf(Map<String, Object?> m) {
  if (_str(m['sqhash']).isNotEmpty) return '无损';
  if (_str(m['320hash']).isNotEmpty) return '320K';
  if (_str(m['hash']).isNotEmpty) return '128K';
  return '';
}

String _singerOf(Object? raw) {
  final names = <String>[];
  for (final a in _list(raw)) {
    final m = _map(a);
    final n = _str(m?['author_name']);
    if (n.isNotEmpty) names.add(n);
  }
  return names.join(' / ');
}

/// 酷狗的图片 URL 带一个尺寸占位符（.../stdmusic/{size}/2026...jpg），
/// 换成 240 就是列表要的那一档。原样返回也行，但 400 那张要 200KB。
String kugouCover(String url) {
  if (url.isEmpty) return '';
  // 榜单封面（rank/list 的 imgurl）是 http://imge.kugou.com/...，Android 9 起
  // 明文 http 图直接被系统拦掉 —— 表现就是「榜单那一排封面全是占位音符」。
  // imge.kugou.com 支持 https，统一升上去（secureImageUrl 也顺带修酷我老图床）。
  final withSize = url.contains('{size}')
      ? url.replaceAll('{size}', '240')
      : url;
  return secureImageUrl(withSize);
}

// ── 播放链路 ─────────────────────────────────────────────────────────────

String kugouRid(String hash) => 'kg:$hash';

/// 反解 [kugouRid]；不是酷狗标识返回 null。
String? kugouHashOf(String rid) {
  if (!rid.startsWith('kg:')) return null;
  final h = rid.substring(3).trim();
  return h.isEmpty ? null : h;
}

/// hash → 可播直链。酷狗匿名就给，这是三个平台里最短的一条路。
///
/// 这条按服务端给的那一档播（实测永远 128k mp3）。要更高档走
/// [resolveKugouRidLink]。
Future<String> resolveKugouRid(
  String rid, {
  HttpClient? client,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final hash = kugouHashOf(rid);
  if (hash == null) {
    throw const SourceException('酷狗标识解不开', kind: SourceErrorKind.invalidUrl);
  }
  final http = client ?? HttpClient();
  final m = await _kugouPlayInfo(http, hash, timeout);
  final url = _str(m['url']);
  if (url.startsWith('http')) return url;
  // status != 1 或 url 空 = 版权/付费/下架。归到 copyright，不进分母。
  final int status = _int(m['status']);
  final String err = _str(m['error']);
  if (status == 0 && err.isNotEmpty) {
    throw SourceException('酷狗没有可播地址：$err', kind: SourceErrorKind.copyright);
  }
  throw const SourceException('酷狗没有可播地址', kind: SourceErrorKind.copyright);
}

/// [resolveKugouRid] 的带档位版本。
///
/// 酷狗的档位开关不是参数而是 **hash**：`playInfo` 的响应里 `extra` 一次给出
/// 四档 hash（`128hash`/`320hash`/`sqhash`/`highhash`），换 hash 去
/// trackercdn 就是换档（`br` 参数被服务端忽略，传 flac 也只影响容器提示）。
///
/// 所以 rid 不用改格式：那条 `kg:<128k hash>` 照样够用，其余三档现取。128k 走
/// `playInfo` 自带的 url（一次请求），更高档各多一次 tracker 请求 —— 换来的
/// 是 320k / 无损 / 24bit Hi-Res 三档真货。
///
/// **回报的是实测档位**，不是请求档位：tracker 会回 `bitRate`/`extName`，据
/// 此判真正拿到哪一档（拿不到更高档时常常掉回 320k 甚至 128k）。
Future<SourceLink> resolveKugouRidLink(
  String rid, {
  MusicQuality quality = MusicQuality.k320,
  HttpClient? client,
  Duration timeout = const Duration(seconds: 8),
  bool exact = false,
}) async {
  final hash = kugouHashOf(rid);
  if (hash == null) {
    throw const SourceException('酷狗标识解不开', kind: SourceErrorKind.invalidUrl);
  }
  final http = client ?? HttpClient();
  final info = await _kugouPlayInfo(http, hash, timeout);
  Object? last;
  for (final level in MusicQuality.ladderFor(
    MusicPlatform.kugou,
    quality,
    exact: exact,
    // 内置酷狗直连（playInfo + trackercdn）只有 128k/320k/无损/24Bit 四档，
    // 没有 Hi-Res、全景声、母带；别拿平台能力表去白问那三档。
    capability: const <MusicQuality>[
      MusicQuality.k128,
      MusicQuality.k320,
      MusicQuality.flac,
      MusicQuality.flac24bit,
    ],
  )) {
    try {
      if (level == MusicQuality.k128) {
        final url = _str(info['url']);
        if (!url.startsWith('http')) {
          throw const SourceException(
            '酷狗没有可播地址',
            kind: SourceErrorKind.copyright,
          );
        }
        return SourceLink(
          url,
          quality: _actualQuality(info['bitRate'], info['extName']) ?? level,
        );
      }
      final tierHash = _tierHashOf(info, level);
      if (tierHash.isEmpty) {
        throw SourceException(
          '酷狗这一首没有 ${level.label} 那份母带',
          kind: SourceErrorKind.copyright,
        );
      }
      final got = await _kugouTracker(http, tierHash, timeout);
      final url = _trackerUrlOf(got);
      if (url.isEmpty) {
        throw SourceException(
          '酷狗这一首的 ${level.label} 拿不到',
          kind: SourceErrorKind.copyright,
        );
      }
      return SourceLink(
        url,
        quality: _actualQuality(got['bitRate'], got['extName']) ?? level,
      );
    } on SourceException catch (e) {
      last = e;
      // 风控不降级：换一档解决不了「这一轮请求不像真人」，继续打只会更糟。
      if (e.kind == SourceErrorKind.riskControl) rethrow;
    }
  }
  throw last is SourceException
      ? last
      : const SourceException('酷狗换链失败', kind: SourceErrorKind.parse);
}

/// `playInfo`：一条曲目四档 hash、时长、封面、版权状态都在这里。
Future<Map<String, Object?>> _kugouPlayInfo(
  HttpClient http,
  String hash,
  Duration timeout,
) {
  return _kugouJson(
    http,
    Uri.parse(
      'https://m.kugou.com/app/i/getSongInfo.php?cmd=playInfo&hash=$hash',
    ),
    timeout,
  );
}

/// trackercdn v2：换档真正的那一击。
///
/// `key = md5(hash + 'kgcloudv2')` 是这套接口的签名，不是可选项。
Future<Map<String, Object?>> _kugouTracker(
  HttpClient http,
  String hash,
  Duration timeout,
) {
  final key = md5.convert(utf8.encode('${hash}kgcloudv2')).toString();
  return _kugouJson(
    http,
    Uri.parse(
      'http://trackercdn.kugou.com/i/v2/?key=$key&hash=$hash&br=flac'
      '&appid=1005&pid=2&cmd=25&behavior=play',
    ),
    timeout,
  );
}

/// playInfo 里某一档的 hash；那一首没有这档就返回空串。
String _tierHashOf(Map<String, Object?> info, MusicQuality level) {
  final extra = _map(info['extra']);
  final key = switch (level) {
    // 母带 / 全景声是网易云那一侧的档，酷狗没有，按它的最高档要；
    // flac24bit 与 hires 都指向那份 24bit flac（highhash）。
    MusicQuality.master ||
    MusicQuality.hires ||
    MusicQuality.flac24bit ||
    MusicQuality.atmos => 'highhash',
    MusicQuality.flac => 'sqhash',
    MusicQuality.k320 => '320hash',
    MusicQuality.k128 => '128hash',
  };
  return _str(extra?[key]);
}

/// tracker 的直链在 `url` 数组里，另外还给一份 `backupUrl`。
String _trackerUrlOf(Map<String, Object?> m) {
  for (final raw in [m['url'], m['backupUrl']]) {
    for (final u in _list(raw)) {
      final s = _str(u);
      if (s.startsWith('http')) return s;
    }
  }
  return '';
}

/// `bitRate` + `extName` → 实测档位。
///
/// 单位坑：`playInfo` 的 bitRate 是 kbps（128 / 1825），tracker 的是 bps
/// （128023 / 1824787）——按量级判，别信字段名。
MusicQuality? _actualQuality(Object? rawRate, Object? rawExt) {
  var bps = _int(rawRate);
  if (bps <= 0) return null;
  if (bps < 10000) bps *= 1000;
  final ext = _str(rawExt).toLowerCase();
  if (ext == 'flac') {
    // 无损母带约 1.0 Mbps，24bit 的那份（highhash）是 1.8 Mbps 上下。
    return bps >= 1400000 ? MusicQuality.flac24bit : MusicQuality.flac;
  }
  return bps >= 300000 ? MusicQuality.k320 : MusicQuality.k128;
}

/// GET + 解 JSON：酷狗两条链（playInfo / trackercdn）共用这一层。
Future<Map<String, Object?>> _kugouJson(
  HttpClient http,
  Uri uri,
  Duration timeout,
) async {
  final String body;
  try {
    final req = await http.getUrl(uri).timeout(timeout);
    req.headers.set(HttpHeaders.userAgentHeader, _kgUa);
    final resp = await req.close().timeout(timeout);
    if (resp.statusCode != HttpStatus.ok) {
      final int code = resp.statusCode;
      throw SourceException('酷狗 HTTP $code', kind: _kindOf(code));
    }
    body = await resp
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(timeout);
  } on SourceException {
    rethrow;
  } on TimeoutException {
    throw const SourceException('酷狗换链接超时', kind: SourceErrorKind.network);
  } on SocketException catch (e) {
    throw SourceException('酷狗连不上：$e', kind: SourceErrorKind.network);
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    throw const SourceException('酷狗返回不认识', kind: SourceErrorKind.parse);
  }
  final m = _map(decoded);
  if (m == null) {
    throw const SourceException('酷狗返回结构不认识', kind: SourceErrorKind.parse);
  }
  return m;
}

SourceErrorKind _kindOf(int status) => switch (status) {
  403 || 412 || 429 => SourceErrorKind.riskControl,
  404 || 410 || 416 => SourceErrorKind.invalidUrl,
  _ => SourceErrorKind.parse,
};

/// 一条播放链路：[resolveKugouRid] 接进调度器。
SourceSpec kugouSourceSpec() => SourceSpec(
  id: 'kugou-direct',
  platform: '酷狗',
  name: '官方直链',
  desc: 'getSongInfo 匿名直链；四档靠 trackercdn 换 hash，最高 Hi-Res',
  seed: 60,
  trustedMaster: true,
  accepts: (rid) => rid.startsWith('kg:'),
  fetch: (rid) => resolveKugouRid(rid),
  // 档位开关是 hash 不是参数，见 resolveKugouRidLink。
  fetchQuality: (rid, quality) => resolveKugouRidLink(rid, quality: quality),
  // 只要这一档（跨平台换源用，见 SourceSpec.fetchExact）。
  fetchExact: (rid, quality) =>
      resolveKugouRidLink(rid, quality: quality, exact: true),
);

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
