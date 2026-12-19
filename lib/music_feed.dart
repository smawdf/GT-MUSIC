import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'account/netease_weapi.dart';
import 'music_kugou.dart';
import 'music_kuwo.dart';
import 'music_migu.dart';
import 'music_platform.dart';
import 'music_qq.dart';
import 'remote_catalog.dart';

/// 播放量文案：照抄 MeiloX 的格式化规则（FindMusicScreen.kt:245-249）——
/// 上亿报「x.x亿」，上万报「x.x万」，再小就原样。
///
/// 一个自然数不够表达量级：歌单广场里 194906 和 1210987 摆在一起，「19.5万」
/// 与「121.1万」一眼分得出高低，而两位原始数字要数位数。
String formatPlayCount(int n) {
  if (n >= 100000000) return '${(n / 100000000).toStringAsFixed(1)}亿';
  if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}万';
  return n.toString();
}

/// 音乐模式的内容源（网易云公开 web 接口，无需登录）。
///
/// 为什么要这个文件：界面已经照 MeiloX（一个网易云客户端）抄完了，但此前音乐
/// 只有「搜索」这一条入口 —— 首页/发现页永远是听书的热播榜与单集专辑，于是照
/// 着音乐 App 排版出来的卡片里装的还是书。这里补齐首页需要的那三类真实内容：
///
/// | 区块 | 接口 | 实测（2026-10-27） |
/// | --- | --- | --- |
/// | 每日推荐 | `/api/personalized/newsong?type=recommend` | 10 条，带封面与时长 |
/// | 推荐歌单 | `/api/personalized/playlist?limit=12` | 10 条 |
/// | 榜单 | `/api/toplist/detail` | 65 个（飙升/新歌/原创/热歌…） |
/// | 歌单详情 | `/api/playlist/detail?id=` | 一首 200 首全给（含 id/歌手/时长） |
///
/// 全部只要 `Referer: https://music.163.com/` + `Cookie: os=pc`，不签名不加密。
/// 曲目本身不在这里取直链 —— 播放仍走 [neteaseSourceSpec] 那条 `wy:` 链路，
/// 与搜索出来的歌完全同一条路。
class MusicSong {
  const MusicSong({
    required this.id,
    required this.name,
    required this.artist,
    this.album = '',
    this.cover = '',
    this.seconds = 0,
    this.source = MusicPlatform.netease,
    this.rid = '',
    this.albumId = 0,
    this.quality = '',
  });

  final int id;
  final String name;
  final String artist;
  final String album;
  final String cover;
  final int seconds;

  /// 这首来自哪个平台的首页。
  final MusicPlatform source;

  /// 播放标识（wy: / qq: / kg: 前缀）。空串 = 按 [source] 现拼。
  final String rid;

  /// 专辑 id。只有酷狗用得上：它的榜单响应里没有封面 URL，只给 album_id，
  /// 要再问一次 album/info 才拿得到图。其余平台恒为 0。
  final int albumId;

  /// 这一首源站实际给到的档位（`128k` / `320k` / `flac` / `无损` …）。
  /// 空串 = 这家没在列表里报档位。歌单/专辑页逐曲的档位牌读它。
  final String quality;

  MusicSong copyWith({String? cover, String? quality}) => MusicSong(
    id: id,
    name: name,
    artist: artist,
    album: album,
    cover: cover ?? this.cover,
    seconds: seconds,
    source: source,
    rid: rid,
    albumId: albumId,
    quality: quality ?? this.quality,
  );

  /// 交给播放链路的 rid。三条链路认三个前缀，所以这一处必须写死来源，
  /// 不能等到播放器再猜。
  ///
  /// 酷我是唯一的例外：它的曲库 id 与听书的书号共用一套「裸数字」写法，而
  /// 听书那七条链路（source.dart 的 kuwo.car / kuwo.anti.* …）就是按
  /// `^\d+$` 收的。音乐侧必须自己带 `kw:` 前缀，否则搜到的歌会被听书链路
  /// 抢走 —— 实测那条路只能拿到 128K，评书口对音乐 id 还会回一张人声提示片。
  /// 前缀一加，两条链各认各的：`kw:` 进音乐链路（LX 脚本 / 酷我音乐签名口），
  /// 裸数字留给听书。
  String get playRid {
    if (source == MusicPlatform.kuwo) {
      final raw = rid.isNotEmpty ? rid : '$id';
      return raw.startsWith(MusicPlatform.kuwo.ridPrefix)
          ? raw
          : '${MusicPlatform.kuwo.ridPrefix}$raw';
    }
    if (rid.isNotEmpty) return rid;
    return switch (source) {
      MusicPlatform.netease => 'wy:$id',
      MusicPlatform.qq => 'qq:$id',
      MusicPlatform.kugou => 'kg:$id',
      // 上面已经带过前缀了，走到这一行只可能是手拼的假数据。
      MusicPlatform.kuwo => '$id',
      // 咪咕的 rid 是 mg:<contentId>:<copyrightId>，搜索结果里一定带；
      // 手拼的假数据没有 copyrightId，只能交裸 id 让链路报错。
      MusicPlatform.migu => rid.isNotEmpty ? rid : '$id',
    };
  }

  /// 列表副标题：歌手 · 专辑。
  ///
  /// 专辑名与歌手名一样时只留一份 —— 网易云单曲常把两个字段填成同一个值，
  /// 实机上就是「Wangzihui · Wangzihui」这种蠢重复（2026-10-27 gt2 实拍）。
  String get subtitle {
    if (album.isEmpty || album.toLowerCase() == artist.toLowerCase()) {
      return artist;
    }
    if (artist.isEmpty) return album;
    return '$artist · $album';
  }

  /// 列表用的精简副标：歌手超过 3 位只留前 3 位 + 「等 N 位」。
  ///
  /// 合唱曲（「手牵手」五十多位歌手）用 [subtitle] 会把一行撑到十几行高，
  /// 整张列表失去节奏。详情/播放页仍用完整 [subtitle]，这里只服务列表行。
  String get subtitleCompact {
    final names = artist
        .split(RegExp(r'\s*/\s*|\s*、\s*|\s*&\s*'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final shown = names.length <= 3
        ? artist
        : '${names.take(3).join(' / ')} 等 ${names.length} 位';
    if (album.isEmpty || album.toLowerCase() == artist.toLowerCase()) {
      return shown;
    }
    if (shown.isEmpty) return album;
    return '$shown · $album';
  }

  String get lengthLabel {
    if (seconds <= 0) return '';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    final mm = m.toString();
    final ss = s.toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  /// 换成播放链路认的 [RemoteBook]。
  ///
  /// 和 [NeteaseCatalog.search] 出来的形状逐字段一致（sourceId=wy、单集、
  /// trackSeconds 有时长），所以收藏、历史、播放页、歌词全都不用改。
  RemoteBook toRemote() => RemoteBook(
    id: id.toString(),
    title: name,
    artist: artist,
    author: album,
    cover: cover,
    desc: '',
    categoryId: '',
    sourceId: source.id,
    episodeCount: 1,
    trackSeconds: seconds,
    rid: playRid,
  );
}

/// 一个「推荐货架」：源站首页的某一段推荐流（如 QQ 的「猜你想听」）。
///
/// 与 [MusicPlaylist] 的区别是它装的是可直接播放的曲目（横滑单曲卡），不是
/// 需要再点进去取歌的歌单卡。[MusicFeed.sections] 就是这些段的集合 —— 首页
/// 按块把它们摊出来，点一首就把整段当待播队列。
class MusicSection {
  const MusicSection({required this.title, required this.songs});

  final String title;
  final List<MusicSong> songs;

  bool get isEmpty => songs.isEmpty;
}

/// 歌单 / 榜单。两者在这里是同一个形状 —— 榜单本来就是网易云自己的歌单，
/// 详情都走 `/api/playlist/detail`。
class MusicPlaylist {
  const MusicPlaylist({
    required this.id,
    required this.name,
    this.cover = '',
    this.desc = '',
    this.trackCount = 0,
    this.playCount = 0,
    this.tag = '',
    this.source = MusicPlatform.netease,
    this.kind = 'playlist',
    this.albumId = 0,
    this.mid = '',
    this.quality = '',
  });

  final int id;
  final String name;
  final String cover;
  final String desc;
  final int trackCount;

  /// 播放量（源站统计，原样搬，不做跨源归一化）。
  ///
  /// 卡片右上那枚徽标要的是它，不是 [trackCount]：网易云歌单的「多少首」和
  /// 「多少人听过」是两个量级，混用会让一张 90 首的歌单显示成 90。
  final int playCount;

  final String tag;

  /// 这张表来自哪个平台。
  final MusicPlatform source;

  /// 取歌要打哪个接口：`playlist`（歌单详情）还是 `toplist`（榜单详情）。
  ///
  /// 网易云两者是同一件事（榜单就是官方歌单，都走 playlist/detail），但 QQ 的
  /// 「歌单」是 disstid、「榜单」是 topid，酷狗的「歌单」是 specialid、「榜单」
  /// 是 rankid —— 光看 id 分不出该打哪个口，所以让列表项自己带上。
  final String kind;

  /// 卡片没给封面时用来补图的那张专辑（酷狗精选歌单用它）。
  final int albumId;

  /// 字符串 id 的平台（QQ 的专辑是 albumMid，不是数字）。
  ///
  /// QQ 的专辑/歌手全站只用 mid 标识，酷狗与网易云用数字 id —— 硬塞进 [id]
  /// 会把「000MkMni19ClKG」解析成 0。所以另开一格，取曲目时优先用它。
  final String mid;

  /// 搜索行带下来的音质标签（只有 QQ / 酷狗 / 酷我给得出，其余为空）。
  final String quality;

  bool get isToplist => kind == 'toplist';

  String get subtitle {
    if (tag.isEmpty && trackCount <= 0) return '';
    final n = trackCount.toString();
    if (tag.isEmpty) return '$n 首';
    if (trackCount <= 0) return tag;
    return '$tag · $n 首';
  }
}

/// 分页元数据按源站原始行数计算，避免过滤无效歌曲后错位。
class MusicSongPage extends UnmodifiableListView<MusicSong> {
  MusicSongPage(super.source, {required this.nextOffset, required this.hasMore});

  final int nextOffset;
  final bool hasMore;
}

/// 接口出口。抽成接口只为单测能塞假服务器，生产只有 [HttpMusicClient]。
abstract class MusicClient {
  /// 这个客户端取的是哪个平台。
  MusicPlatform get platform;

  Future<List<MusicSong>> news();

  /// 推荐歌单。[cat] 是分类名（网易云的「华语 / 摇滚 / 古风…」）；传 null 或
  /// 空表示「推荐」。只有网易云支持按分类取，QQ 与酷狗忽略它（它们的分类是
  /// 另一套 id 空间，见 docs/ui-design.md 的发现页小节）。
  Future<List<MusicPlaylist>> playlists({String? cat});

  Future<List<MusicPlaylist>> toplists();

  /// 一张表（歌单或榜单）的全部曲目。
  ///
  /// 参数收 [MusicPlaylist] 而不是 int：三个平台的「歌单 id 空间」互不相通，
  /// 而且 QQ/酷狗还要靠 [MusicPlaylist.kind] 决定打哪个接口 —— 只传 id
  /// 的话，这个信息就丢了。
  Future<List<MusicSong>> songs(MusicPlaylist playlist);

  /// 再取一页曲目（艺术家页的「加载更多」用）。没有分页口的平台回空表 ——
  /// 调用方据此把「加载更多」收起来，不留一颗按了没反应的键。
  Future<List<MusicSong>> songsPage(
    MusicPlaylist playlist, {
    required int offset,
    int limit = 50,
  }) async => const <MusicSong>[];

  void close() {}
}

/// 按平台造一个客户端。生产路径唯一入口，测试里各自注入假实现。
MusicClient musicClientFor(MusicPlatform platform, {String? cookie}) =>
    switch (platform) {
      MusicPlatform.netease => HttpMusicClient(cookie: cookie),
      // 带 cookie 才有「每日30首」；不带就是匿名热歌榜（见 music_qq.dart 的 news）。
      MusicPlatform.qq => QqMusicClient(cookie: cookie),
      // 同理：带 cookie 才有「每日推荐 30 首」，不带就退回匿名 TOP500。
      MusicPlatform.kugou => KugouMusicClient(cookie: cookie),
      // 酷我 / 咪咕没有匿名榜单接口，不进首页推荐；但它们的专辑/歌单详情
      // 需要 songsOf → 这里必须给出一个只实现 songs 的客户端。
      MusicPlatform.kuwo => KuwoMusicClient(client: HttpClient()),
      MusicPlatform.migu => MiguMusicClient(client: HttpClient()),
    };

class MusicFeedException implements Exception {
  const MusicFeedException(this.message);
  final String message;
  @override
  String toString() => 'MusicFeedException: $message';
}

class HttpMusicClient implements MusicClient {
  HttpMusicClient({
    HttpClient? client,
    Uri? base,
    this.timeout = const Duration(seconds: 10),
    this.cookie,
  }) : _client = client ?? HttpClient(),
       _base = base ?? Uri.parse(kBase);

  /// 登录态 cookie（网易云是 `MUSIC_U`，来自内嵌 WebView 的系统 cookie jar）。
  ///
  /// 同一个接口两种内容：带上它 `/api/personalized/*` 回答「推荐给这个账号」，
  /// 不带就是游客热门。所以个性化不需要额外接口，只需要把 cookie 递进来。
  final String? cookie;

  static const String kBase = 'https://music.163.com';

  final HttpClient _client;
  final Uri _base;
  final Duration timeout;

  @override
  MusicPlatform get platform => MusicPlatform.netease;

  /// 推荐歌单一次取多少。界面是两列网格，12 条正好 6 行，不留半行。
  static const int playlistLimit = 12;

  /// 榜单只放前 8 个：65 个全排出来没人滑到底，而且界面是横滑一排。
  static const int toplistLimit = 8;

  Future<Map<String, dynamic>> _get(
    String path, [
    Map<String, String>? query,
  ]) async {
    final uri = _base.replace(path: path, queryParameters: query);
    final req = await _client.getUrl(uri).timeout(timeout);
    req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
    req.headers.set(HttpHeaders.refererHeader, 'https://music.163.com/');
    // os=pc 是公开 web 接口的口径，不是登录态；不带它部分接口会回 code 400。
    // 登录 cookie 只能在它后面追加，替换掉会连游客口径一起丢。
    final String acct = cookie == null || cookie!.isEmpty ? '' : '; $cookie';
    req.headers.set(HttpHeaders.cookieHeader, 'os=pc$acct');
    final resp = await req.close().timeout(timeout);
    final body = await resp.transform(utf8.decoder).join().timeout(timeout);
    if (resp.statusCode != HttpStatus.ok) {
      final code = resp.statusCode;
      throw MusicFeedException('HTTP $code @ $path');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (e) {
      final msg = e.message;
      throw MusicFeedException('不是 JSON：$msg');
    }
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return decoded.cast<String, dynamic>();
    throw const MusicFeedException('返回结构不认识');
  }

  @override
  Future<List<MusicSong>> news() async {
    // 登录后先试「每日30首」：/api/personalized/newsong 只有 10 条，而且是
    // 游客口径的「猜你喜欢」，和账号自己那 30 首不是一回事。取不到（cookie
    // 过期、weapi 改版）就静默回落，首页不能因为账号口挂了整栏空掉。
    if (cookie != null && cookie!.isNotEmpty) {
      try {
        final daily = await dailySongs();
        if (daily.isNotEmpty) return daily;
      } catch (_) {
        // 落到下面游客口径
      }
    }
    final d = await _get('/api/personalized/newsong', const {
      'type': 'recommend',
    });
    return [
      for (final raw in _list(d['result']))
        if (raw is Map) _songOf(raw.cast<String, dynamic>()),
    ];
  }

  /// 登录态下的「每日30首」。
  ///
  /// 走 weapi：/weapi/v3/discovery/recommend/songs。这是网页版「每日歌曲
  /// 推荐」那一栏的口径 —— 匿名打它回 code 301（要登录），所以只有带 cookie
  /// 才调。payload 里 csrf 从 cookie 的 __csrf 取；读接口其实不校验它，
  /// 但网页端一定带，跟着带没有代价。
  Future<List<MusicSong>> dailySongs() async {
    final c = (cookie ?? '').trim();
    if (c.isEmpty) return const <MusicSong>[];
    final d = await _postWeapi(
      '/weapi/v3/discovery/recommend/songs',
      <String, Object?>{'csrf_token': _csrfOf(c)},
    );
    return parseNeteaseDailySongs(d);
  }

  /// weapi 的 POST：params + encSecKey 两个表单字段，cookie 必须带着。
  Future<Map<String, dynamic>> _postWeapi(
    String path,
    Map<String, Object?> payload,
  ) async {
    final enc = NeteaseWeapi().encrypt(payload);
    final uri = _base.replace(path: path);
    final req = await _client.postUrl(uri).timeout(timeout);
    req.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
    );
    req.headers.set(HttpHeaders.refererHeader, 'https://music.163.com/');
    req.headers.set(HttpHeaders.cookieHeader, 'os=pc; ${cookie!.trim()}');
    req.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
      charset: 'utf-8',
    );
    req.write(
      'params=${Uri.encodeQueryComponent(enc['params']!)}'
      '&encSecKey=${Uri.encodeQueryComponent(enc['encSecKey']!)}',
    );
    final resp = await req.close().timeout(timeout);
    final body = await resp.transform(utf8.decoder).join().timeout(timeout);
    if (resp.statusCode != HttpStatus.ok) {
      throw MusicFeedException('HTTP ${resp.statusCode} @ $path');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (e) {
      throw MusicFeedException('不是 JSON：${e.message}');
    }
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return decoded.cast<String, dynamic>();
    throw const MusicFeedException('返回结构不认识');
  }

  static String _csrfOf(String cookie) {
    final m = RegExp(r'(?:^|;\s*)__csrf=([^;]+)').firstMatch(cookie);
    return m?.group(1) ?? '';
  }

  @override
  Future<List<MusicPlaylist>> playlists({String? cat}) async {
    // 两条口子：不带分类走「个性化推荐」，带分类走「歌单广场按分类取」。
    // 后者是 MeiloX 发现页 chips 的数据来源（FindMusicScreen.kt 的分类清单），
    // 实测 2026-11-02：/api/playlist/list?cat=华语&order=hot 回 playlists[]，
    // 字段是 id/name/coverImgUrl/playCount/trackCount/description（没有
    // copywriter），而 /api/top/playlist 是 404 —— 别换成后者。
    final bool byCat = cat != null && cat.isNotEmpty && cat != '全部';
    final d = byCat
        ? await _get('/api/playlist/list', <String, String>{
            'cat': cat,
            'order': 'hot',
            'offset': '0',
            'total': 'true',
            'limit': '$playlistLimit',
          })
        : await _get('/api/personalized/playlist', <String, String>{
            'limit': '$playlistLimit',
          });
    return [
      for (final raw in _list(byCat ? d['playlists'] : d['result']))
        if (raw is Map) _playlistOf(raw.cast<String, dynamic>()),
    ];
  }

  @override
  Future<List<MusicPlaylist>> toplists() async {
    final d = await _get('/api/toplist/detail');
    final out = <MusicPlaylist>[];
    for (final raw in _list(d['list'])) {
      if (raw is! Map) continue;
      final m = raw.cast<String, dynamic>();
      out.add(
        MusicPlaylist(
          id: _int(m['id']),
          name: _str(m['name']),
          cover: _str(m['coverImgUrl']).isEmpty
              ? _str(m['picUrl'])
              : _str(m['coverImgUrl']),
          desc: _str(m['description']),
          trackCount: _int(m['trackCount']),
          playCount: _int(m['playCount']),
          tag: _str(m['updateFrequency']),
          source: MusicPlatform.netease,
          kind: 'toplist',
        ),
      );
      if (out.length >= toplistLimit) break;
    }
    return out;
  }

  @override
  Future<List<MusicSong>> songs(MusicPlaylist playlist) =>
      switch (playlist.kind) {
        // 搜索页的专辑/歌手行点进来走这两条：歌单详情口按歌单 id 取，
        // 专辑/歌手的 id 属于另外两套空间，走错了只会回一张空表。
        'album' => albumSongs(playlist.id),
        'artist' => artistSongs(playlist.id),
        _ => playlistSongs(playlist.id),
      };

  /// 一张专辑的全部曲目：`/api/album/{id}`，曲目挂在 `album.songs[]` 里
  /// （2026-11-03 实测：`{"code":200,"album":{...,"songs":[...]}}`，顶层
  /// 没有 songs；`/api/v1/album/{id}` 才是顶层 songs，两条都兼容着取）。
  ///
  /// 字段形状与歌单详情的 `tracks[]` 一致（id / name / artists /
  /// album.picUrl / duration 毫秒），所以复用 [_trackOf]。
  Future<List<MusicSong>> albumSongs(int albumId) async {
    final d = await _get('/api/album/$albumId');
    final album = d['album'];
    final songs = _list(album is Map ? album['songs'] : null);
    return [
      for (final raw in songs.isEmpty ? _list(d['songs']) : songs)
        if (raw is Map) _trackOf(raw.cast<String, dynamic>()),
    ];
  }

  /// 一位歌手的热门曲目：`/api/artist/{id}`，曲目在 `hotSongs[]`。
  ///
  /// 只取热歌（接口也只给这一档）：搜索页点了就是想听，全量作品要翻页接口，
  /// 不该为了列表等十几秒。
  Future<List<MusicSong>> artistSongs(int artistId) async {
    final d = await _get('/api/artist/$artistId');
    return [
      for (final raw in _list(d['hotSongs']))
        if (raw is Map) _trackOf(raw.cast<String, dynamic>()),
    ];
  }

  /// 一位歌手的**全量**曲目分页：`/api/v1/artist/songs?id=&offset=&limit=`。
  ///
  /// 2026-11-04 实测：周杰伦 id 6452 偏移 0/50/100 都能取（`songs[]`），
  /// 而 `/api/artist/{id}` 只给 hotSongs 那 50 首 —— 页面上「591 首歌曲」
  /// 与列表 50 行的口径差就靠这条补。
  @override
  Future<List<MusicSong>> songsPage(
    MusicPlaylist playlist, {
    required int offset,
    int limit = 50,
    String order = 'hot',
  }) async {
    if (playlist.kind == 'artist') {
      if (playlist.mid.isNotEmpty) return const <MusicSong>[];
      final d = await _get(
        '/api/v1/artist/songs?id=${playlist.id}&offset=$offset&limit=$limit'
        '&order=${order == 'time' ? 'time' : 'hot'}',
      );
      return [
        for (final raw in _list(d['songs']))
          if (raw is Map) _trackOf(raw.cast<String, dynamic>()),
      ];
    }
    // 专辑接口一次给全，不翻页。
    if (playlist.kind == 'album') return const <MusicSong>[];
    // 歌单 / 榜单：v6 详情只认 n（总条数），s 偏移被忽略 —— 所以要「前
    // offset+limit 条」再切出这一页。接口一次最多回 trackCount 条，够用。
    final want = offset + limit;
    final d = await _get(
      '/api/v6/playlist/detail?id=${playlist.id}&n=$want&s=0',
    );
    final pl = d['playlist'] ?? d['result'];
    final tracks = _list(pl is Map ? pl['tracks'] : null);
    final rows = tracks.skip(offset).take(limit);
    return [
      for (final raw in rows)
        if (raw is Map) _trackOf(raw.cast<String, dynamic>()),
    ];
  }

  Future<List<MusicSong>> playlistSongs(int playlistId) async {
    // 旧口 /api/playlist/detail 现在回空 tracks（实测 2026-11-09 code200 但
    // tracks=0），必须走 v6 并按 n 一次要够。s 偏移被忽略，只能靠 n 控制条数。
    var d = await _get('/api/v6/playlist/detail', {
      'id': playlistId.toString(),
      'n': '1000',
      's': '0',
    });
    var pl = d['playlist'] ?? d['result'];
    var tracks = _list(pl is Map ? pl['tracks'] : null);
    final total = pl is Map ? (pl['trackCount'] as num?)?.toInt() ?? 0 : 0;
    // 大歌单（>1000）再按 trackCount 要一次，别停在 1000。
    if (total > tracks.length) {
      d = await _get('/api/v6/playlist/detail', {
        'id': playlistId.toString(),
        'n': '$total',
        's': '0',
      });
      pl = d['playlist'] ?? d['result'];
      final more = _list(pl is Map ? pl['tracks'] : null);
      if (more.length > tracks.length) tracks = more;
    }
    return [
      for (final raw in tracks)
        if (raw is Map) _trackOf(raw.cast<String, dynamic>()),
    ];
  }

  @override
  void close() => _client.close(force: true);

  /// 每日推荐单条：外层有 picUrl/name，曲目信息在 song 里。
  MusicSong _songOf(Map<String, dynamic> raw) {
    final song = raw['song'];
    final m = song is Map ? song.cast<String, dynamic>() : raw;
    // 两套字段口径都要认：旧口 album/artists/duration，v3/v6 新口 al/ar/dt。
    final album = m['album'] is Map
        ? m['album'] as Map
        : (m['al'] is Map ? m['al'] as Map : null);
    final pic = album == null
        ? ''
        : (_str(album['picUrl']).isNotEmpty
              ? _str(album['picUrl'])
              : _str(album['blPicUrl']));
    final cover = _secure(
      _str(raw['picUrl']).isNotEmpty ? _str(raw['picUrl']) : pic,
    );
    return MusicSong(
      id: _int(m['id']),
      name: _str(m['name']).isEmpty ? _str(raw['name']) : _str(m['name']),
      artist: _artists(m['artists'] ?? m['ar']),
      album: album == null ? '' : _str(album['name']),
      cover: cover,
      seconds: _int(m['duration'] ?? m['dt']) ~/ 1000,
      source: MusicPlatform.netease,
      rid: 'wy:${_int(m['id'])}',
    );
  }

  /// 歌单详情里的一首：字段是平的，专辑自带封面。
  MusicSong _trackOf(Map<String, dynamic> m) {
    // 歌单详情（/api/v6/playlist/detail）的 tracks[] 用的是 al/ar/dt：
    // 只读 album/artists/duration 会拿到空封面 → UI 回落成歌单封面，
    // 整张歌单每首歌都用同一张封面（用户报的就是这个）。两套口径都认。
    final album = m['album'] is Map
        ? m['album'] as Map
        : (m['al'] is Map ? m['al'] as Map : null);
    final pic = album == null
        ? ''
        : (_str(album['picUrl']).isNotEmpty
              ? _str(album['picUrl'])
              : _str(album['blPicUrl']));
    return MusicSong(
      id: _int(m['id']),
      name: _str(m['name']),
      artist: _artists(m['artists'] ?? m['ar']),
      album: album == null ? '' : _str(album['name']),
      cover: _secure(pic),
      seconds: _int(m['duration'] ?? m['dt']) ~/ 1000,
      source: MusicPlatform.netease,
      rid: 'wy:${_int(m['id'])}',
    );
  }

  MusicPlaylist _playlistOf(Map<String, dynamic> m) {
    final pic = _secure(
      _str(m['picUrl']).isNotEmpty ? _str(m['picUrl']) : _str(m['coverImgUrl']),
    );
    return MusicPlaylist(
      id: _int(m['id']),
      name: _str(m['name']),
      cover: pic,
      // 推荐口给 copywriter（编辑写的一句话），分类口给 description。
      desc: _str(m['copywriter']).isNotEmpty
          ? _str(m['copywriter'])
          : _str(m['description']),
      trackCount: _int(m['trackCount']),
      playCount: _int(m['playCount']),
      // 推荐歌单没有 updateFrequency，用编辑写的一句话当标签（可能为空）。
      tag: _str(m['copywriter']),
      source: MusicPlatform.netease,
      kind: 'playlist',
    );
  }

  /// 封面一律升到 https。
  ///
  /// 网易云老接口（`/api/personalized/newsong`）回的是 `http://p1.music.126.net/...`，
  /// 而新接口（歌单）已经是 https —— Android 9 起明文图会被系统丢弃，实机上
  /// 每日推荐一栏就全是占位音符（2026-10-27 gt2 实测）。服务器两个协议都通，
  /// 那就统一改成能通的这个。
  static String _secure(String url) =>
      url.startsWith('http://') ? url.replaceFirst('http://', 'https://') : url;

  static String _artists(Object? raw) {
    if (raw is! List) return '';
    final names = <String>[];
    for (final a in raw) {
      if (a is Map) {
        final n = _str(a['name']);
        if (n.isNotEmpty) names.add(n);
      }
    }
    return names.join(' / ');
  }

  static String _str(Object? v) => v == null ? '' : v.toString().trim();

  static int _int(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(_str(v)) ?? 0;
  }

  static List<Object?> _list(Object? v) => v is List ? v : const <Object?>[];
}

/// 网易云「每日30首」的解析（weapi /v3/discovery/recommend/songs）。
///
/// 与 /api/personalized/newsong 的字段名不同：这里歌手在 `ar[]`、专辑在
/// `al{name,picUrl}`、时长是毫秒的 `dt`。认这两个名字，也保留 `artists` /
/// `album` / `duration` 的旧形状 —— 同一份解析器两种口径都能吃，省得改版就崩。
///
/// 返回空表 = 没登录 / 没数据 / 结构不认识（调用方据此回落游客口径）。
List<MusicSong> parseNeteaseDailySongs(Object? json) {
  if (json is! Map) return const <MusicSong>[];
  final data = json['data'] is Map ? json['data'] as Map : json;
  final raw = data['dailySongs'] ?? data['recommend'] ?? json['dailySongs'];
  if (raw is! List) return const <MusicSong>[];
  final out = <MusicSong>[];
  for (final e in raw) {
    if (e is! Map) continue;
    final id = e['id'];
    final name = e['name'];
    if (id is! int || name is! String || name.trim().isEmpty) continue;
    final al = e['al'] is Map
        ? e['al'] as Map
        : (e['album'] is Map ? e['album'] as Map : const <Object?, Object?>{});
    final dt = e['dt'] ?? e['duration'];
    final pic = al['picUrl'] ?? al['blPicUrl'] ?? '';
    out.add(
      MusicSong(
        id: id,
        name: name.trim(),
        artist: _joinArtistNames(e['ar'] ?? e['artists']),
        album: al['name'] is String ? (al['name'] as String).trim() : '',
        cover: pic is String && pic.startsWith('http://')
            ? pic.replaceFirst('http://', 'https://')
            : (pic is String ? pic : ''),
        seconds: dt is int ? dt ~/ 1000 : 0,
        source: MusicPlatform.netease,
        rid: 'wy:$id',
      ),
    );
  }
  return out;
}

String _joinArtistNames(Object? raw) {
  if (raw is! List) return '';
  final names = <String>[];
  for (final a in raw) {
    if (a is Map && a['name'] is String) {
      final n = (a['name'] as String).trim();
      if (n.isNotEmpty) names.add(n);
    }
  }
  return names.join(' / ');
}

/// 首页/发现页一次要的全部内容。
///
/// 三段各自独立取：新歌接口挂了不该让榜单一起空 —— 音乐模式的第一屏宁可少一块，
/// 也不要整页报错。
class MusicFeed {
  const MusicFeed({
    this.platform = MusicPlatform.netease,
    this.news = const <MusicSong>[],
    this.playlists = const <MusicPlaylist>[],
    this.toplists = const <MusicPlaylist>[],
    this.sections = const <MusicSection>[],
    this.errors = const <String>[],
  });

  /// 这份内容来自哪个平台（首页按平台缓存，也是「来源」标签的依据）。
  final MusicPlatform platform;

  final List<MusicSong> news;
  final List<MusicPlaylist> playlists;
  final List<MusicPlaylist> toplists;

  /// 平台自己的推荐货架（如 QQ 的「猜你想听」「大家都在听」）。没有就是空表。
  final List<MusicSection> sections;

  /// 哪个接口没取到。只打日志与调试，不往界面上写 —— 用户不关心接口名。
  final List<String> errors;

  bool get isEmpty =>
      news.isEmpty && playlists.isEmpty && toplists.isEmpty && sections.isEmpty;

  /// 进程内缓存：首页与发现页共用一份，切 tab 不重打网络（同 [HomeFeed] 的口径）。
  ///
  /// 三个平台各一份，键是「平台 + 账号」—— 换了账号还交出上一个人的推荐，
  /// 是这类「个性化缓存」最典型的串号 bug；换了平台却交出上一个平台的歌单，
  /// 是同一个 bug 的另一种长相。
  static final Map<String, MusicFeed> _cache = <String, MusicFeed>{};

  static String _key(MusicPlatform platform, String? cookie, String? cat) =>
      '${platform.id}|${_accountKey(cookie) ?? ''}|${cat ?? ''}';

  /// 网易云那份（老调用点要的默认口径）。
  static MusicFeed? get cached => cachedOf(MusicPlatform.netease);

  /// 只有平台与账号都对得上才交缓存；`cookie` 为 null 表示游客口径。
  static MusicFeed? cachedOf(
    MusicPlatform platform, {
    String? cookie,
    String? cat,
  }) => _cache[_key(platform, cookie, cat)];

  static void clearCache() => _cache.clear();

  static String? _accountKey(String? cookie) =>
      cookie == null || cookie.isEmpty ? null : cookie;

  static Future<MusicFeed> load({
    MusicPlatform platform = MusicPlatform.netease,
    MusicClient? client,
    String? cookie,
    String? cat,
  }) async {
    final owned = client == null;
    final c = client ?? musicClientFor(platform, cookie: cookie);
    var news = const <MusicSong>[];
    var playlists = const <MusicPlaylist>[];
    var toplists = const <MusicPlaylist>[];
    var sections = const <MusicSection>[];
    final errors = <String>[];
    final tasks = <Future<void>>[
      () async {
        try {
          news = await c.news();
        } catch (e) {
          errors.add('新歌：$e');
        }
      }(),
      () async {
        try {
          playlists = await c.playlists(cat: cat);
        } catch (e) {
          errors.add('歌单：$e');
        }
      }(),
      () async {
        try {
          toplists = await c.toplists();
        } catch (e) {
          errors.add('榜单：$e');
        }
      }(),
      // 只有 QQ 这类能一次给多段推荐流的客户端才有 sections；其余平台跳过。
      if (c is QqMusicClient)
        () async {
          try {
            sections = await c.sections();
          } catch (e) {
            errors.add('推荐流：$e');
          }
        }(),
    ];
    await Future.wait<void>(tasks);
    if (owned) c.close();
    final feed = MusicFeed(
      platform: platform,
      news: news,
      playlists: playlists,
      toplists: toplists,
      sections: sections,
      errors: errors,
    );
    if (!feed.isEmpty) _cache[_key(platform, cookie, cat)] = feed;
    return feed;
  }

  /// 只重取「推荐歌单」这一段，news / toplists 沿用 [base]。
  ///
  /// 发现页切分类时用：分类只影响 playlists，news/toplists 跟它无关。若照
  /// [load] 那样三段全重取，切一次三家就是 9 个请求、其中 6 个白跑，还慢。
  /// [base] 为空（这家还没加载过）时调用方自己走 [load]。
  static Future<MusicFeed> loadPlaylistsOnly({
    required MusicPlatform platform,
    MusicClient? client,
    String? cookie,
    String? cat,
    MusicFeed? base,
  }) async {
    final owned = client == null;
    final c = client ?? musicClientFor(platform, cookie: cookie);
    var playlists = const <MusicPlaylist>[];
    final errors = <String>[];
    try {
      playlists = await c.playlists(cat: cat);
    } catch (e) {
      errors.add('歌单：$e');
      // 取不到就沿用旧的一批，别让切分类把这一家的歌单整段清空。
      playlists = base?.playlists ?? const <MusicPlaylist>[];
    }
    if (owned) c.close();
    final feed = MusicFeed(
      platform: platform,
      news: base?.news ?? const <MusicSong>[],
      playlists: playlists,
      toplists: base?.toplists ?? const <MusicPlaylist>[],
      sections: base?.sections ?? const <MusicSection>[],
      errors: errors,
    );
    if (!feed.isEmpty) _cache[_key(platform, cookie, cat)] = feed;
    return feed;
  }

  /// 再取一页曲目（艺术家页的「加载更多」）。平台没有分页口就回空表。
  static Future<List<MusicSong>> songsPage(
    MusicPlaylist playlist, {
    required int offset,
    int limit = 50,
    MusicClient? client,
    String order = 'hot',
  }) async {
    final owned = client == null;
    final c = client ?? musicClientFor(playlist.source);
    try {
      // [MusicClient] deliberately keeps the old three-argument contract so
      // third-party / mock implementations (including Migu) stay source
      // compatible. The four clients with a real server-side ordering switch
      // are dispatched by concrete type; everyone else gets the legacy call.
      if (c is HttpMusicClient) {
        return await c.songsPage(
          playlist,
          offset: offset,
          limit: limit,
          order: order,
        );
      }
      if (c is QqMusicClient) {
        return await c.songsPage(
          playlist,
          offset: offset,
          limit: limit,
          order: order,
        );
      }
      if (c is KugouMusicClient) {
        return await c.songsPage(
          playlist,
          offset: offset,
          limit: limit,
          order: order,
        );
      }
      if (c is KuwoMusicClient) {
        return await c.songsPage(
          playlist,
          offset: offset,
          limit: limit,
          order: order,
        );
      }
      return await c.songsPage(playlist, offset: offset, limit: limit);
    } finally {
      if (owned) c.close();
    }
  }

  /// 歌单/榜单详情。列表页只需要一次，所以不缓存整张表，交给页面自己持有。
  static Future<List<MusicSong>> songsOf(
    MusicPlaylist playlist, {
    MusicClient? client,
  }) async {
    final owned = client == null;
    final c = client ?? musicClientFor(playlist.source);
    try {
      return await c.songs(playlist);
    } finally {
      if (owned) c.close();
    }
  }
}
