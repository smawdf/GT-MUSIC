import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'music_feed.dart';
import 'music_kugou.dart';
import 'music_netease.dart';
import 'music_platform.dart';
import 'music_qq.dart';
import 'music_search_rows.dart';

// ── 跨平台搜歌（换源用）────────────────────────────────────────────────
//
// 和 `music_qq.dart` / `music_kugou.dart` 里那几个 MusicClient 的分工：
// 那些客户端负责「这个平台首页给什么」（榜单、歌单、推荐），各自只调得动榜单
// 那两个接口；换源要的是另一件事 —— 一句「歌名 歌手」的模糊搜索、只取前几首、
// 并且要能在三家之间来回问。混进客户端只会把两种解析逻辑缠在一起，所以这里
// 单开一个口。
//
// 四个平台的现状（2026-11-02 / 11-04 实测，全部匿名可用）：
// - 网易云：`/api/search/get/web`（NeteaseClient.search 已有，这里只做映射）；
// - QQ：`shc.y.qq.com/soso/fcgi-bin/client_search_cp`，返回 `data.song.list[]`
//   （musicu 嵌套时为 `req.data.body.song.list[]`），
//   每条带 `songmid` / `songname` / `singer[].name` / `albumname` / `interval`；
//   播放走官方 vkey 直连（lib/music_qq_direct.dart），rid 用 [qqRid] 打包
//   mid + 歌名 + 歌手（歌名歌手是 LX tx 脚本要的，直连只用 mid）；
// - 酷狗：`mobilecdn.kugou.com/api/v3/search/song`，返回 `data.info[]`，每条带
//   `hash`（128k）/ `320hash` / `sqhash` / `songname` / `singername` / `duration` /
//   `album_id`。换档不在 rid 里做，[resolveKugouRidLink] 会拿 128k hash 去问
//   playInfo 再按档挑，所以 rid 只存 `kg:<128k hash>` 这一份。
// - 咪咕：`app.u.nf.migu.cn/pc/resource/song/item/search/v1.0`（PC 新口），
//   回的是裸数组，行里直接带 `mg:<contentId>[:<copyrightId>]`。解析器与
//   搜索页共用 [parseMiguPcSongs]，见 [_miguHits]。
//
// 失败语义：任何一家的异常都吞成空列表。换源是「多问一家」，不是「必须答」，
// 一家挂住不该让整张表报错 —— 表下面还有音质可以调，用户不该被一次超时挡住。

/// 换源搜歌时每个平台最多摆几首。
///
/// 三首是刻意的：搜索接口的第一页动辄三十条，全摆出来用户要在里面挑半天，
/// 挑错一首的代价是把别的歌混进歌库。三首之内覆盖「原唱 / 现场 / 翻唱」的
/// 常见排列，再多就是噪音。
const int kSongSearchLimit = 3;

/// 搜索页每个平台摆几条。
///
/// 十五不是随手取的：三平台全开时一屏列表就是四十五条，再多用户只能滑；
/// 而搜索页不是换源，第一页就够回答「有没有这首歌」。
const int kMusicSearchLimit = 15;

/// 搜索页的一行：一首歌 + 这个源站能给出的最高音质。
///
/// 三家的信息量不一样，[quality] 允许为空：QQ 在行里直接给
/// `size128/size320/sizeflac` 四个体积字段，酷狗给 `hash/320hash/sqhash`
/// 三个哈希，**网易云的搜索接口什么都不给**（要再发一次详情请求才知道码率，
/// 为了一屏列表多发十五次请求不划算）。空就是「不知道」，界面上不画标签 ——
/// 猜一个 128K 标上去比不标更糟。
class MusicSongHit {
  const MusicSongHit({
    required this.song,
    this.quality = '',
    this.popularity,
    this.isOriginal,
    this.versionNote = '',
  });

  final MusicSong song;

  /// `无损` / `320K` / `128K` / 空串（未知）。
  final String quality;

  /// 归一化平台热度（0..100）。
  final int? popularity;

  /// 平台原唱标记（true 原唱 / false 翻唱 / null 未知）。
  final bool? isOriginal;

  /// 副标题 / 别名 / 版本提示。
  final String versionNote;
}

/// 搜歌用的注入出口（单测塞假响应，不必起服务器）。
typedef SongGetter = Future<String> Function(
  Uri uri,
  Map<String, String> headers,
);

/// POST 出口（QQ 的 musicu 只认 POST + JSON body）。
typedef SongPoster = Future<String> Function(
  Uri uri,
  Map<String, String> headers,
  String body,
);

/// 每个来源独立翻页。失败保留原偏移，取完的来源不再请求。
typedef MusicSearchPage = ({
  List<MusicSearchRow> rows,
  Map<MusicSearchSource, int> next,
  Set<MusicSearchSource> failed,
});

/// 跨平台搜歌。持有自己的 [HttpClient]，用完 [dispose]。
class MusicSongSearch {
  MusicSongSearch({
    HttpClient? client,
    NeteaseClient? netease,
    this.getter,
    this.poster,
    this.timeout = const Duration(seconds: 8),
  }) : _client = client ?? _newClient(),
       _netease = netease,
       _ownsClient = client == null && netease == null;

  /// 自有 client 每次新建都收紧超时：后台放久了 keep-alive 会半开。
  /// 检索链路复用连接（25s 空闲回收、每主机最多 6 条），省掉反复握手。
  static HttpClient _newClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..idleTimeout = const Duration(seconds: 25)
    ..maxConnectionsPerHost = 6;

  HttpClient _client;
  final SongGetter? getter;
  final SongPoster? poster;
  final Duration timeout;
  final bool _ownsClient;

  /// 网易云那次搜索要借 [NeteaseClient]（它的响应是对象不是 JSON 串）；
  /// 第一次用到才建，纯换 QQ/酷狗的用户不必多一份连接池。
  NeteaseClient? _netease;

  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0 Safari/537.36';

  /// 问 [platform] 要「歌名 歌手」的前 [limit] 首。
  ///
  /// 关键词为空、网络出错、响应不是 JSON，一律返回空列表（理由见文件头）。
  Future<List<MusicSong>> search(
    MusicPlatform platform,
    String keyword, {
    int limit = kSongSearchLimit,
    bool fetchCovers = true,
  }) async {
    final rows = await hits(
      platform,
      keyword,
      limit: limit,
      fetchCovers: fetchCovers,
    );
    return <MusicSong>[for (final h in rows) h.song];
  }

  /// 与 [search] 同一条链路，额外带上音质标签与封面（搜索页用）。
  Future<List<MusicSongHit>> hits(
    MusicPlatform platform,
    String keyword, {
    int limit = kMusicSearchLimit,
    int offset = 0,
    bool fetchCovers = true,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty || limit <= 0) return const <MusicSongHit>[];
    try {
      return switch (platform) {
        MusicPlatform.netease => await _neteaseHits(kw, limit, offset),
        MusicPlatform.qq => parseQqSongHits(
          await _getText(_qqSearchUri(kw, limit, offset)),
          limit: limit,
        ),
        MusicPlatform.kugou => parseKugouSongHits(
          await _getText(_kugouSearchUri(kw, limit, offset)),
          limit: limit,
        ),
        // 咪咕：歌曲搜索是另一个解析器（裸数组），行里自带 mg: rid。
        // 换源与「历史旧歌补 rid」都要用这条路，所以统一成同形的 hits。
        MusicPlatform.migu => await _miguHits(kw, limit, offset),
        // 酷我的 rid 是裸数字，能直接落进 source spec 表（`kuwoRid` 认 `^\\d+$`），
        // 所以它和另外三家一样是一等搜索平台，只是首页 feed 里没有位置。
        // 酷我的 rid 是裸数字…（注：解析完要补一次封面，见 _kuwoHits）
        MusicPlatform.kuwo => await _kuwoHits(
          kw,
          limit,
          offset,
          fetchCovers: fetchCovers,
        ),
      };
    } catch (_) {
      return const <MusicSongHit>[];
    }
  }

  /// 并发问几个平台，按 [platforms] 给的顺序拼成一张表。
  ///
  /// **不跨源去重**：同一个歌名在三家各有一条，各自标着来源，这是用户想看到的
  /// 「哪家有什么」；按书名歌手去重会把另外两家藏起来（听书搜索页那边的
  /// `Query.bookKey` 去重是另一个问题 —— 那里一条结果对应一本书，这里是同一
  /// 首歌的不同供货方，语义不一样）。
  Future<List<MusicSongHit>> searchAll(
    String keyword, {
    List<MusicPlatform>? platforms,
    int limitPerPlatform = kMusicSearchLimit,
  }) async {
    final list = (platforms == null || platforms.isEmpty)
        ? MusicPlatform.values
        : platforms;
    final lists = await Future.wait(<Future<List<MusicSongHit>>>[
      for (final p in list) hits(p, keyword, limit: limitPerPlatform),
    ]);
    return <MusicSongHit>[for (final rows in lists) ...rows];
  }

  /// 搜歌单。目前只有网易云给匿名入口（QQ 的 disstid 搜索要签名，酷狗的歌单
  /// 检索在主站 H5 上走 `/api/v3/search/special`，实测要求设备指纹）。
  Future<List<MusicPlaylist>> playlists(
    String keyword, {
    int limit = kMusicSearchLimit,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty || limit <= 0) return const <MusicPlaylist>[];
    try {
      final client = _netease ??= NeteaseClient(client: _client);
      return parseNeteasePlaylists(
        await client.searchPlaylists(kw, limit: limit),
        limit: limit,
      );
    } catch (_) {
      return const <MusicPlaylist>[];
    }
  }

  /// 咪咕那一路：PC 歌曲搜索回的是裸数组，[parseMiguPcSongs] 已经给出
  /// `mg:<contentId>[:<copyrightId>]` 的 rid。没有 rid 的行（缺 contentId 的
  /// 坏数据）在这里丢掉 —— 交出去也播不了，只会让调用方多判一次空。
  Future<List<MusicSongHit>> _miguHits(String keyword, int limit, int offset) async {
    final rows = parseMiguPcSongs(
      await _getText(_miguSongUri(keyword, limit, offset)),
      limit: limit,
    );
    return <MusicSongHit>[
      for (final row in rows)
        if (row.song != null)
          MusicSongHit(
            song: row.song!,
            quality: row.quality,
            versionNote: row.versionNote,
          ),
    ];
  }

  /// 网易云那一路：搜完顺手换一次封面。
  ///
  /// 搜索响应只给 `album.picId`（一个哈希），拼不出 url；[NeteaseClient.covers]
  /// 一次最多换 20 张，正好覆盖一屏。换不到就不换 —— 列表回落平台首字徽章，
  /// 不能为了封面把整张表拖成空。
  Future<List<MusicSongHit>> _neteaseHits(
    String keyword,
    int limit,
    int offset,
  ) async {
    final client = _netease ??= NeteaseClient(client: _client);
    final rawSongs = await client.search(keyword, limit: limit, offset: offset);
    final songs = parseNeteaseSongs(rawSongs, limit: limit);
    // NeteaseSong 带排序元数据；parseNeteaseSongs 保持旧签名，这里按 id 回查。
    final metaById = <int, NeteaseSong>{for (final r in rawSongs) r.id: r};
    if (songs.isEmpty) return const <MusicSongHit>[];
    final ids = <int>[for (final s in songs) s.id];
    var covers = const <int, String>{};
    var qualities = const <int, String>{};
    // 封面与音质是两次独立的锦上添花：任意一次失败都只是那一列不显示，
    // 不能因此把整张搜索结果拖成空表。
    await Future.wait(<Future<void>>[
      () async {
        try {
          covers = await client.covers(ids);
        } catch (_) {}
      }(),
      () async {
        try {
          qualities = await client.qualities(ids);
        } catch (_) {}
      }(),
    ]);
    return <MusicSongHit>[
      for (final s in songs)
        MusicSongHit(
          song: covers[s.id] == null ? s : s.copyWith(cover: covers[s.id]),
          // 网易云的搜索接口不给码率，这里由批量详情补上，搜索行才会像
          // QQ / 酷狗 / 酷我那样带音质小牌（用户反馈「只有 QQ 能显示音质」）。
          quality: qualities[s.id] ?? '',
          popularity: metaById[s.id]?.popularity,
          isOriginal: switch (metaById[s.id]?.originCoverType) {
            1 => true,
            2 => false,
            _ => null,
          },
          versionNote: metaById[s.id]?.versionNote ?? '',
        ),
    ];
  }

  /// 搜索页的主入口：一个类型、若干源站，并发取回一张表。
  ///
  /// 和 [searchAll] 的区别不只是「多了几个类型」：那边是换源候选（同一首歌在
  /// 三家各一条，用来挑一份能播的），这边是浏览（哪家有什么），所以照样不去重，
  /// 顺序按 [sources] 给。
  ///
  /// [sources] 为空时按全部源站走；个别源站没有这个类型的匿名口（咪咕歌曲
  /// 只有检索、酷我 MV 要 kw_token 之类）就让那一路回空 —— 缺格不是错误。
  Future<List<MusicSearchRow>> rows(
    MusicSearchKind kind,
    String keyword, {
    List<MusicSearchSource>? sources,
    int limit = kMusicSearchLimit,
    int offset = 0,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty || limit <= 0) return const <MusicSearchRow>[];
    final list = (sources == null || sources.isEmpty)
        ? MusicSearchSource.values
        : sources;
    final page = await rowsPage(
      kind,
      kw,
      offsets: {for (final source in list) source: offset},
      limit: limit,
    );
    return page.rows;
  }

  Future<MusicSearchPage> rowsPage(
    MusicSearchKind kind,
    String keyword, {
    required Map<MusicSearchSource, int> offsets,
    int limit = kMusicSearchLimit,
  }) async {
    keyword = keyword.trim();
    if (keyword.isEmpty || limit <= 0 || offsets.isEmpty) {
      return (
        rows: const <MusicSearchRow>[],
        next: const <MusicSearchSource, int>{},
        failed: const <MusicSearchSource>{},
      );
    }
    final requests = offsets.entries.toList();
    final lists = await Future.wait([
      for (final entry in requests)
        _rowsOf(entry.key, kind, keyword, limit, entry.value),
    ]);
    final merged = <MusicSearchRow>[];
    final next = <MusicSearchSource, int>{};
    final failed = <MusicSearchSource>{};
    for (var i = 0; i < requests.length; i++) {
      final source = requests[i].key;
      final offset = requests[i].value;
      final rows = lists[i];
      if (rows == null) {
        failed.add(source);
        next[source] = offset;
      } else {
        merged.addAll(rows);
        if (rows.length >= limit) next[source] = offset + limit;
      }
    }
    if (failed.isNotEmpty && failed.length == requests.length) {
      throw const MusicFeedException('所有搜索源都未响应');
    }
    return (
      rows: kind == MusicSearchKind.artist
          ? filterArtistRows(merged, keyword)
          : merged,
      next: next,
      failed: failed,
    );
  }

  Future<List<MusicSearchRow>?> _rowsOf(
    MusicSearchSource source,
    MusicSearchKind kind,
    String keyword,
    int limit,
    int offset,
  ) async {
    try {
      final rows = await (switch (source) {
        MusicSearchSource.netease => _neteaseRows(kind, keyword, limit, offset),
        MusicSearchSource.qq => _qqRows(kind, keyword, limit, offset),
        MusicSearchSource.kugou => _kugouRows(kind, keyword, limit, offset),
        MusicSearchSource.kuwo => _kuwoRows(kind, keyword, limit, offset),
        MusicSearchSource.migu => _miguRows(kind, keyword, limit, offset),
      });
      // 平台自报的 0 基名次（含翻页 offset）；只挂在真正由该平台返回的行上。
      return <MusicSearchRow>[
        for (var i = 0; i < rows.length; i++)
          rows[i].copyWith(platformRank: offset + i),
      ];
    } catch (_) {
      return null;
    }
  }

  Future<List<MusicSearchRow>> _neteaseRows(
    MusicSearchKind kind,
    String keyword,
    int limit,
    int offset,
  ) async {
    switch (kind) {
      case MusicSearchKind.song:
        final hits = await _neteaseHits(keyword, limit, offset);
        return <MusicSearchRow>[for (final h in hits) _songRow(h)];
      case MusicSearchKind.playlist:
        final client = _netease ??= NeteaseClient(client: _client);
        return <MusicSearchRow>[
          for (final p in parseNeteasePlaylists(
            await client.searchPlaylists(keyword, limit: limit, offset: offset),
            limit: limit,
          ))
            _playlistRow(p),
        ];
      case MusicSearchKind.album:
        return parseNeteaseAlbums(
          await _getText(_neteaseSearchUri(keyword, 10, limit, offset)),
          limit: limit,
        );
      case MusicSearchKind.artist:
        return parseNeteaseArtists(
          await _getText(_neteaseSearchUri(keyword, 100, limit, offset)),
          limit: limit,
        );
    }
  }

  Future<List<MusicSearchRow>> _qqRows(
    MusicSearchKind kind,
    String keyword,
    int limit,
    int offset,
  ) async {
    switch (kind) {
      case MusicSearchKind.song:
        return <MusicSearchRow>[
          for (final h in parseQqSongHits(
            await _getText(_qqSearchUri(keyword, limit, offset)),
            limit: limit,
          ))
            _songRow(h),
        ];
      case MusicSearchKind.album:
        // smartbox 只回 2–4 张，剩下的拿这位歌手的专辑列表补齐：
        // QQ 的关键词专辑检索（search_type:1 / client_search_cp t=1..5）匿名全空。
        final smart = await _getText(_qqSmartboxUri(keyword));
        final suggestions = parseQqSmartbox(smart, kind: kind, limit: limit);
        final rows = offset > 0 ? const <MusicSearchRow>[] : suggestions;
        // 首屏的建议占了前几格。后续从专辑列表尚未显示的位置继续，
        // 建议与列表有交集时由页面按 mid 去掉重叠项。
        final begin = offset > suggestions.length ? offset - suggestions.length : 0;
        if (rows.length >= limit) return rows;
        final mid = qqTopSingerMid(smart);
        if (mid.isEmpty) return rows;
        return mergeAlbumRows(
          rows,
          parseQqAlbumList(
            await _postJson(_qqMusicu, _qqAlbumListBody(mid, limit, begin)),
            limit: limit,
          ),
          limit,
        );
      case MusicSearchKind.artist:
        if (offset > 0) return const [];
        return parseQqSmartbox(
          await _getText(_qqSmartboxUri(keyword)),
          kind: kind,
          limit: limit,
        );
      case MusicSearchKind.playlist:
        List<MusicSearchRow> rows;
        try {
          rows = parseQqPlaylists(
            await _postJson(_qqMusicu, _qqPlaylistBody(keyword, limit, offset)),
            limit: limit,
          );
        } catch (_) {
          rows = const <MusicSearchRow>[];
        }
        if (rows.isNotEmpty) return rows;
        // 单测只塞了 poster 时别去打真实网络；有 getter（或线上）才走兜底口。
        if (poster != null && getter == null) return rows;
        return parseQqPlaylists(
          await _getText(_qqPlaylistFallbackUri(keyword, limit, offset)),
          limit: limit,
        );
    }
  }

  Future<List<MusicSearchRow>> _kugouRows(
    MusicSearchKind kind,
    String keyword,
    int limit,
    int offset,
  ) async {
    switch (kind) {
      case MusicSearchKind.song:
        return <MusicSearchRow>[
          for (final h in parseKugouSongHits(
            await _getText(_kugouSearchUri(keyword, limit, offset)),
            limit: limit,
          ))
            _songRow(h),
        ];
      case MusicSearchKind.playlist:
        return parseKugouPlaylists(
          await _getText(_kugouTypedUri('special', keyword, limit, offset)),
          limit: limit,
        );
      case MusicSearchKind.album:
        return parseKugouAlbums(
          await _getText(_kugouTypedUri('album', keyword, limit, offset)),
          limit: limit,
        );
      case MusicSearchKind.artist:
        return parseKugouArtists(
          await _getText(_kugouTypedUri('singer', keyword, limit, offset)),
          limit: limit,
        );
    }
  }

  Future<List<MusicSearchRow>> _kuwoRows(
    MusicSearchKind kind,
    String keyword,
    int limit,
    int offset,
  ) async {
    switch (kind) {
      case MusicSearchKind.song:
        final parsed = parseKuwoSongs(
          await _getText(_kuwoUri(keyword, 'music', limit, offset)),
          limit: limit,
        );
        final covers = await _kuwoCoverMap(<String>[
          for (final r in parsed) r.id,
        ]);
        return <MusicSearchRow>[
          for (final row in parsed) _rowWithCover(row, covers[row.id] ?? ''),
        ];
      case MusicSearchKind.playlist:
        return parseKuwoPlaylists(
          await _getText(_kuwoUri(keyword, 'playlist', limit, offset)),
          limit: limit,
        );
      case MusicSearchKind.album:
        return parseKuwoAlbums(
          await _getText(_kuwoUri(keyword, 'album', limit, offset)),
          limit: limit,
        );
      case MusicSearchKind.artist:
        return parseKuwoArtists(
          await _getText(_kuwoUri(keyword, 'artist', limit, offset)),
          limit: limit,
        );
    }
  }

  Future<List<MusicSearchRow>> _miguRows(
    MusicSearchKind kind,
    String keyword,
    int limit,
    int offset,
  ) async {
    switch (kind) {
      case MusicSearchKind.song:
        return parseMiguPcSongs(
          await _getText(_miguSongUri(keyword, limit, offset)),
          limit: limit,
        );
      case MusicSearchKind.album:
        return parseMiguPcAlbums(
          await _getText(_miguAlbumUri(keyword, limit, offset)),
          limit: limit,
        );
      case MusicSearchKind.artist:
        return parseMiguPcArtists(
          await _getText(_miguArtistUri(keyword, limit, offset)),
          limit: limit,
        );
      case MusicSearchKind.playlist:
        // 关键词命中的歌单走 PC 新口；一条都不命中就退回官方歌单广场，
        // 至少给真歌单而不是空表（广场不是关键词命中，meta 会标出来）。
        final rows = parseMiguPcPlaylists(
          await _getText(_miguPlaylistUri(keyword, limit, offset)),
          limit: limit,
        );
        if (rows.length >= limit) return rows;
        final square = await _getText(_miguSquareUri(offset ~/ limit + 1));
        return mergePlaylistRows(
          rows,
          parseMiguSquarePlaylists(square, keyword: keyword, limit: limit),
          limit,
        );
    }
  }

  /// 一行歌曲：把 [MusicSongHit] 摊平成搜索页的行。
  MusicSearchRow _songRow(
    MusicSongHit hit, {
    int? platformRank,
  }) => MusicSearchRow(
    kind: MusicSearchKind.song,
    source: MusicSearchSource.ofPlatform(hit.song.source),
    id: '${hit.song.id}',
    title: hit.song.name,
    subtitle: hit.song.artist,
    cover: hit.song.cover,
    meta: hit.song.lengthLabel,
    quality: hit.quality,
    song: hit.song,
    popularity: hit.popularity,
    isOriginal: hit.isOriginal,
    versionNote: hit.versionNote,
    platformRank: platformRank,
  );

  /// 一行歌单：能打开就把 [MusicPlaylist] 挂上，打不开（酷我）就只留文字。
  MusicSearchRow _playlistRow(MusicPlaylist p) => MusicSearchRow(
    kind: MusicSearchKind.playlist,
    source: MusicSearchSource.ofPlatform(p.source),
    id: '${p.id}',
    title: p.name,
    subtitle: p.desc,
    cover: p.cover,
    meta: p.trackCount > 0 ? '${p.trackCount} 首' : '',
    playlist: p,
  );

  /// 网易云的分类搜索口：一个 API 靠 type 分流（1 歌 / 10 专辑 / 100 歌手 /
  /// 1000 歌单）。
  static Uri _neteaseSearchUri(String keyword, int type, int limit, int offset) =>
      Uri.parse('https://music.163.com/api/search/get/web').replace(
        queryParameters: <String, String>{
          's': keyword,
          'type': '$type',
          'offset': '$offset',
          'limit': '$limit',
        },
      );

  /// QQ 的 smartbox：搜索建议级接口，匿名可用，但服务端按热度只给 2–4 条。
  /// 专辑与歌手没有别的匿名入口，只能接受这个数量级。
  static Uri _qqSmartboxUri(String keyword) =>
      Uri.parse('https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg')
          .replace(
            queryParameters: <String, String>{
              'key': keyword,
              'format': 'json',
              'g_tk': '5381',
              'loginUin': '0',
              'hostUin': '0',
              'inCharset': 'utf8',
              'outCharset': 'utf-8',
              'notice': '0',
              'platform': 'yqq',
              'needNewCode': '0',
            },
          );

  /// QQ 的 musicu 总入口。歌单检索与歌手专辑列表都往这里 POST 一段 JSON。
  static Uri get _qqMusicu =>
      Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg');

  /// QQ 歌单检索：`search_type:3` 走的是桌面端搜索服务，匿名可用。
  ///
  /// 同一路径 `search_type:4` 回 MV、`0` 回歌曲，而 **`1`（专辑）恒空** ——
  /// 所以专辑只能靠 smartbox + 歌手专辑列表拼，见 [_qqAlbumListBody]。
  static String _qqPlaylistBody(String keyword, int limit, int offset) =>
      jsonEncode(<String, Object?>{
        'comm': <String, Object?>{'ct': '19', 'cv': '1859', 'uin': '0'},
        'req': <String, Object?>{
          'module': 'music.search.SearchCgiService',
          'method': 'DoSearchForQQMusicDesktop',
          'param': <String, Object?>{
            'grp': 1,
            'num_per_page': limit,
            'page_num': offset ~/ limit + 1,
            'query': keyword,
            'search_type': 3,
          },
        },
      });

  /// QQ 歌单的 soso 兜底口：musicu 回 `req.code:2001`（空）时改问这里。
  static Uri _qqPlaylistFallbackUri(String keyword, int limit, int offset) =>
      Uri.parse('https://shc.y.qq.com/soso/fcgi-bin/client_music_search_songlist')
          .replace(
            queryParameters: <String, String>{
              'remoteplace': 'txt.yqq.playlist',
              'page_no': '${offset ~/ limit}',
              'num_per_page': '$limit',
              'query': keyword,
              'format': 'json',
            },
          );

  /// QQ 歌手专辑列表：按 singerMid 分页取这位歌手的专辑。
  ///
  /// 这是「QQ 专辑只有 2 条」的补全口 —— 关键词检索在 QQ 没有匿名入口，但
  /// 「这位歌手有哪些专辑」是公开的。
  static String _qqAlbumListBody(String singerMid, int limit, int offset) =>
      jsonEncode(<String, Object?>{
        'comm': <String, Object?>{'ct': '20', 'cv': '1602', 'uin': '0'},
        'req': <String, Object?>{
          'module': 'music.musichallAlbum.AlbumListServer',
          'method': 'GetAlbumList',
          'param': <String, Object?>{
            'singerMid': singerMid,
            'begin': offset,
            'num': limit,
            'order': 1,
          },
        },
      });

  /// 酷狗的分类检索口：song / special / album / singer 共用一套参数。
  static Uri _kugouTypedUri(String path, String keyword, int limit, int offset) =>
      Uri.parse('http://mobilecdn.kugou.com/api/v3/search/$path').replace(
        queryParameters: <String, String>{
          'format': 'json',
          'keyword': keyword,
          'page': '${offset ~/ limit + 1}',
          'pagesize': '$limit',
        },
      );

  /// 酷我的检索口：一个 r.s 靠 ft 分四类（music / playlist / album / artist）。
  /// 响应不是 JSON，解析见 [kuwoItems]。
  static Uri _kuwoUri(String keyword, String ft, int limit, [int offset = 0]) =>
      Uri.parse('http://search.kuwo.cn/r.s').replace(
        queryParameters: <String, String>{
          'all': keyword,
          'ft': ft,
          'itemset': 'web_2013',
          'client': 'kt',
          // 酷我 pn 是 0 基页号。
          'pn': '${offset ~/ limit}',
          'rn': '$limit',
          'rformat': 'json',
          'encoding': 'utf8',
        },
      );

  /// 咪咕的歌单广场（分页，非关键词检索）：data.contents 里是一棵渲染组件树，
  /// 叶子节点带 `action: mgmusic://song-list-info?id=`。
  static Uri _miguSquareUri(int pageNo) =>
      Uri.parse(
        'https://app.c.nf.migu.cn/pc/bmw/page-data/'
        'playlist-square-recommend/v1.0',
      ).replace(
        queryParameters: <String, String>{
          'templateVersion': '2',
          'pageNo': '$pageNo',
        },
      );

  /// 咪咕 v5 网页版的 PC 搜索口（2026-11-04 实测，旧 MIGUM2.0 search_all.do
  /// 只回推荐、不按关键词命中，别再用它搜）。
  static Uri _miguSongUri(String keyword, int limit, int offset) =>
      Uri.parse('https://app.u.nf.migu.cn/pc/resource/song/item/search/v1.0')
          .replace(
            queryParameters: <String, String>{
              'text': keyword,
              'pageNo': '${offset ~/ limit + 1}',
              'pageSize': '$limit',
            },
          );

  static Uri _miguAlbumUri(String keyword, int limit, int offset) =>
      Uri.parse('https://app.u.nf.migu.cn/pc/bmw/album/search/v1.0').replace(
        queryParameters: <String, String>{
          'text': keyword,
          'pageNo': '${offset ~/ limit + 1}',
          'pageSize': '$limit',
        },
      );

  static Uri _miguArtistUri(String keyword, int limit, int offset) =>
      Uri.parse('https://app.u.nf.migu.cn/pc/resource/search/singer/v1.0')
          .replace(
            queryParameters: <String, String>{
              'text': keyword,
              'pageNo': '${offset ~/ limit + 1}',
              'pageSize': '$limit',
            },
          );

  static Uri _miguPlaylistUri(String keyword, int limit, int offset) =>
      Uri.parse('https://app.u.nf.migu.cn/pc/v1.0/content/search_all.do')
          .replace(
            queryParameters: <String, String>{
              'text': keyword,
              'pageNo': '${offset ~/ limit + 1}',
              'pageSize': '$limit',
              'searchSwitch': '{"songlist":1}',
            },
          );

  /// 网络失败后换一只干净的 client：旧连接池里可能全是后台搁死的 socket。
  /// 持有 NeteaseClient 时也让它跟着指向新 client（避免继续用旧连接池）。
  void _resetClient() {
    if (!_ownsClient) return;
    _client.close(force: true);
    _client = _newClient();
    final netease = _netease;
    if (netease != null) {
      netease.dispose();
      _netease = NeteaseClient(client: _client);
    }
  }

  void dispose() {
    _netease?.dispose();
    if (_ownsClient) _client.close(force: true);
  }

  static Uri _qqSearchUri(String keyword, int limit, [int offset = 0]) =>
      Uri.parse('https://shc.y.qq.com/soso/fcgi-bin/client_search_cp').replace(
        queryParameters: <String, String>{
          'w': keyword,
          'n': '$limit',
          // QQ soso 的 p 是 1 基页码；按 offset 换算。
          'p': '${offset ~/ limit + 1}',
          'new_json': '1',
          'format': 'json',
        },
      );

  static Uri _kugouSearchUri(String keyword, int limit, [int offset = 0]) =>
      Uri.parse('http://mobilecdn.kugou.com/api/v3/search/song').replace(
        queryParameters: <String, String>{
          'format': 'json',
          'keyword': keyword,
          // 酷狗 page 是 1 基。
          'page': '${offset ~/ limit + 1}',
          'pagesize': '$limit',
          'showtype': '1',
        },
      );

  Future<String> _getText(Uri uri) async {
    final headers = <String, String>{
      HttpHeaders.userAgentHeader: _ua,
      // QQ 的 soso 口子不带 referer 会回空列表（实测 2026-11-02：totalnum=0）。
      HttpHeaders.refererHeader: 'https://y.qq.com/',
    };
    final g = getter;
    if (g != null) return g(uri, headers);
    for (var attempt = 0; attempt < 2; attempt++) {
      HttpClientRequest? req;
      try {
        req = await _client.getUrl(uri).timeout(timeout);
        req.persistentConnection = true;
        headers.forEach(req.headers.set);
        final resp = await req.close().timeout(timeout);
        final body = await resp
            .transform(const Utf8Decoder(allowMalformed: true))
            .join()
            .timeout(timeout);
        if (resp.statusCode != HttpStatus.ok) {
          throw HttpException('搜歌 HTTP ${resp.statusCode}', uri: uri);
        }
        return body;
      } on Object catch (error) {
        try {
          req?.abort();
        } on Object {
          // 请求已经结束 / 假 client：abort 失败不影响原异常。
        }
        if (attempt == 0 &&
            _ownsClient &&
            _retryable(error)) {
          _resetClient();
          continue;
        }
        rethrow;
      }
    }
    throw StateError('unreachable');
  }

  /// 酷我搜索回来的歌不带封面：`abslist` 里没有 pic 字段（实测 2026-11-06），
  /// 但 artistpicserver 的 `rid_pic` 能按 rid 反查专辑封面，一个请求一张。
  /// 结果按 rid 缓存在内存里 —— 列表翻来翻去就那几十首，不必重复问。
  final Map<String, String> _kuwoCovers = <String, String>{};

  Future<String> _kuwoCover(String rid) async {
    if (rid.isEmpty) return '';
    final cached = _kuwoCovers[rid];
    if (cached != null) return cached;
    var cover = '';
    try {
      final raw = await _getText(
        Uri.parse(
          'http://artistpicserver.kuwo.cn/pic.web'
          '?corp=kuwo&type=rid_pic&pictype=500&size=500&rid=$rid',
        ),
      );
      final text = raw.trim();
      if (text.startsWith('http')) cover = _secure(text);
    } catch (_) {
      cover = '';
    }
    _kuwoCovers[rid] = cover;
    return cover;
  }

  Future<Map<String, String>> _kuwoCoverMap(Iterable<String> rids) async {
    final uniq = <String>{
      for (final r in rids)
        if (r.isNotEmpty) r,
    };
    await Future.wait(<Future<void>>[for (final rid in uniq) _kuwoCover(rid)]);
    return <String, String>{
      for (final rid in uniq) rid: _kuwoCovers[rid] ?? '',
    };
  }

  /// 把封面补进一行（[MusicSearchRow] 没有 copyWith，只能整条重建）。
  MusicSearchRow _rowWithCover(MusicSearchRow row, String cover) {
    if (cover.isEmpty) return row;
    return row.copyWith(
      cover: cover,
      song: row.song?.copyWith(cover: cover),
    );
  }

  /// 酷我的歌：解析 + 补封面（[fetchCovers] 为 false 时只解析，
  /// 换源只需要标题/歌手/时长/rid，省掉每首一次的封面 fan-out HTTP）。
  Future<List<MusicSongHit>> _kuwoHits(
    String kw,
    int limit,
    int offset, {
    bool fetchCovers = true,
  }) async {
    final parsed = parseKuwoSongs(
      await _getText(_kuwoUri(kw, 'music', limit, offset)),
      limit: limit,
    );
    if (!fetchCovers) {
      return <MusicSongHit>[
        for (final row in parsed)
          if (row.song != null)
            MusicSongHit(
              song: row.song!,
              quality: row.quality,
              popularity: row.popularity,
              versionNote: row.versionNote,
            ),
      ];
    }
    final covers = await _kuwoCoverMap(<String>[for (final r in parsed) r.id]);
    return <MusicSongHit>[
      for (final row in parsed)
        if (row.song != null)
          MusicSongHit(
            song: row.song!.copyWith(cover: covers[row.id] ?? ''),
            quality: row.quality,
            popularity: row.popularity,
            versionNote: row.versionNote,
          ),
    ];
  }

  /// QQ 的 musicu 只认证 `POST + application/json`；用 GET 带 data= 参数会被
  /// 回 `code:1000`（实测 2026-11-04）。
  Future<String> _postJson(Uri uri, String body) async {
    final headers = <String, String>{
      HttpHeaders.userAgentHeader: _ua,
      HttpHeaders.refererHeader: 'https://y.qq.com/',
    };
    final p = poster;
    if (p != null) return p(uri, headers, body);
    for (var attempt = 0; attempt < 2; attempt++) {
      HttpClientRequest? req;
      try {
        req = await _client.postUrl(uri).timeout(timeout);
        req.persistentConnection = false;
        headers.forEach(req.headers.set);
        // content-type 不能走 headers.set（Dart 会抛），必须用 contentType。
        req.headers.contentType = ContentType.json;
        req.write(body);
        final resp = await req.close().timeout(timeout);
        final text = await resp
            .transform(const Utf8Decoder(allowMalformed: true))
            .join()
            .timeout(timeout);
        if (resp.statusCode != HttpStatus.ok) {
          throw HttpException('QQ POST HTTP ${resp.statusCode}', uri: uri);
        }
        return text;
      } on Object catch (error) {
        try {
          req?.abort();
        } on Object {
          // 同上：abort 失败就按原异常收场。
        }
        if (attempt == 0 && _ownsClient && _retryable(error)) {
          _resetClient();
          continue;
        }
        rethrow;
      }
    }
    throw StateError('unreachable');
  }

  /// 只有连接层失败才值得换 client 重试；HTTP 状态错由调用方如实吞成空表。
  static bool _retryable(Object error) =>
      error is TimeoutException ||
      error is SocketException ||
      error is HandshakeException ||
      error is HttpException;
}

/// 网易云的搜索结果是对象，取前 [limit] 首转成播放链路认的 [MusicSong]。
///
/// id 取源站整数 id，rid 现拼 `wy:<id>`；封面留空 —— 搜索接口不回报封面，
/// 为了三首候选再各发一次详情请求不划算，列表里用平台首字徽章兜住。
List<MusicSong> parseNeteaseSongs(
  List<NeteaseSong> songs, {
  int limit = kSongSearchLimit,
}) {
  final out = <MusicSong>[];
  for (final s in songs) {
    if (out.length >= limit) break;
    final name = s.name.trim();
    if (name.isEmpty) continue;
    out.add(
      MusicSong(
        id: s.id,
        name: name,
        artist: s.artist,
        album: s.album,
        seconds: s.seconds,
        source: MusicPlatform.netease,
        rid: 'wy:${s.id}',
      ),
    );
  }
  return out;
}

/// 解析 QQ 的 `client_search_cp`：`data.song.list[]`。
List<MusicSong> parseQqSongSearch(
  String body, {
  int limit = kSongSearchLimit,
}) => <MusicSong>[for (final h in parseQqSongHits(body, limit: limit)) h.song];

/// 同一条 QQ 响应，连同音质标签一起解。
List<MusicSongHit> parseQqSongHits(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(jsonDecode(body));
  // 老口子回 data.song.list；musicu / client_search_cp 的 new_json 套在
  // req.data.body 下，两处都得认。
  final song = _mapOrNull(_mapOrNull(root?['data'])?['song']) ??
      _mapOrNull(
        _mapOrNull(_mapOrNull(_mapOrNull(root?['req'])?['data'])?['body'])?[
          'song'],
      );
  final list = song?['list'];
  if (list is! List) return const <MusicSongHit>[];
  final out = <MusicSongHit>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final albumMap = _mapOrNull(m['album']);
    final mid = _strOf(m['songmid']).isNotEmpty
        ? _strOf(m['songmid'])
        : _strOf(m['mid']);
    final name = _strOf(m['songname']).isNotEmpty
        ? _strOf(m['songname'])
        : _strOf(m['name']);
    if (mid.isEmpty || name.isEmpty) continue;
    final artist = _joinSingers(m['singer']);
    final seconds = _intOf(m['interval']);
    out.add(
      MusicSongHit(
        song: MusicSong(
          id: _intOf(m['songid']) > 0 ? _intOf(m['songid']) : _intOf(m['id']),
          name: name,
          artist: artist,
          album: _strOf(m['albumname']).isNotEmpty
              ? _strOf(m['albumname'])
              : _strOf(albumMap?['name']),
          // 封面不用再问一次：T002 前缀的专辑图是公开的固定格式，albummid
          // 就是那张图的名字（实测 2026-11-02：200 image/jpeg）。缺专辑时用歌手头像兜底。
          cover: _qqCover(
            _strOf(m['albummid']).isNotEmpty
                ? _strOf(m['albummid'])
                : _strOf(albumMap?['mid']),
          ).isNotEmpty
              ? _qqCover(
                    _strOf(m['albummid']).isNotEmpty
                        ? _strOf(m['albummid'])
                        : _strOf(albumMap?['mid']),
                  )
              : (() {
                  final rawSingers = m['singer'];
                  if (rawSingers is List && rawSingers.isNotEmpty) {
                    final smid = _strOf(_mapOrNull(rawSingers.first)?['mid']);
                    if (smid.isNotEmpty) {
                      return 'https://y.gtimg.cn/music/photo_new/T001R300x300M000$smid.jpg';
                    }
                  }
                  return '';
                })(),
          seconds: seconds,
          source: MusicPlatform.qq,
          // 歌名/歌手/时长一并塞进 rid：LX 的 tx 脚本靠它们站内搜，见 [qqRid]。
          rid: qqRid(mid, name: name, artist: artist, seconds: seconds),
        ),
        quality: _qqQuality(m),
        versionNote: _strOf(m['subtitle']),
      ),
    );
  }
  return out;
}

/// 解析酷狗的 `api/v3/search/song`：`data.info[]`。
List<MusicSong> parseKugouSongSearch(
  String body, {
  int limit = kSongSearchLimit,
}) => <MusicSong>[
  for (final h in parseKugouSongHits(body, limit: limit)) h.song,
];

/// 同一条酷狗响应，连同音质标签与封面一起解。
///
/// 音质的依据是三个哈希而不是码率字段：`sqhash` 在就是无损母带，
/// `320hash` 在就是 320k，只剩 `hash` 就是 128k。换源时
/// [resolveKugouRidLink] 也是照这三档去问 playInfo 的，两边口径一致。
List<MusicSongHit> parseKugouSongHits(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(jsonDecode(body));
  final info = _mapOrNull(root?['data'])?['info'];
  if (info is! List) return const <MusicSongHit>[];
  final out = <MusicSongHit>[];
  for (final item in info) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final hash = _strOf(m['hash']);
    final name = _strOf(m['songname']);
    if (hash.isEmpty || name.isEmpty) continue;
    out.add(
      MusicSongHit(
        song: MusicSong(
          id: _intOf(m['audio_id']),
          name: name,
          artist: _strOf(m['singername']),
          album: _strOf(m['album_name']),
          cover: _kugouCover(m),
          seconds: _intOf(m['duration']),
          source: MusicPlatform.kugou,
          rid: kugouRid(hash),
          albumId: _intOf(m['album_id']),
        ),
        quality: _kugouQuality(m),
        isOriginal: _intOf(m['Original'] ?? m['original']) == 1
            ? true
            : null,
        versionNote: <String>[
          _strOf(m['OtherName']),
          _strOf(m['TopicName']),
          _strOf(m['Auxiliary']),
        ].where((s) => s.isNotEmpty).join(' / '),
      ),
    );
  }
  return out;
}

/// 网易云的歌单搜索结果 → [MusicPlaylist]。
///
/// `tag` 留空：搜索接口不给分类型，硬填「歌单」会和 [MusicPlaylist.subtitle]
/// 里那句「N 首」凑成「歌单 · 90 首」这种把结构当内容的废话。
List<MusicPlaylist> parseNeteasePlaylists(
  List<NeteasePlaylistRow> rows, {
  int limit = kMusicSearchLimit,
}) {
  final out = <MusicPlaylist>[];
  for (final r in rows) {
    if (out.length >= limit) break;
    out.add(
      MusicPlaylist(
        id: r.id,
        name: r.name,
        cover: r.cover,
        // 创建者昵称放进 desc：详情页那行说明原本空着，正好用它填。
        desc: r.creator,
        trackCount: r.trackCount,
        playCount: r.playCount,
        source: MusicPlatform.netease,
        kind: 'playlist',
      ),
    );
  }
  return out;
}

/// QQ 的专辑图：`T002R300x300M000` + albummid。
String _qqCover(String albumMid) => albumMid.isEmpty
    ? ''
    : 'https://y.gtimg.cn/music/photo_new/T002R300x300M000$albumMid.jpg';

/// QQ 的音质：先看更高档的 size_new / hires，再按 flac/ape、320k / 128k 落。
String _qqQuality(Map<String, Object?> m) {
  final file = _mapOrNull(m['file']);

  // file.size_new: [0]=臻品母带, [1]=臻品全景声, [2]=atmos_plus。
  final sizeNew = m['size_new'] ?? file?['size_new'];
  if (sizeNew is List) {
    final master = sizeNew.isNotEmpty ? _intOf(sizeNew[0]) : 0;
    final atmos = (sizeNew.length > 1 ? _intOf(sizeNew[1]) : 0) +
        (sizeNew.length > 2 ? _intOf(sizeNew[2]) : 0);
    if (master > 0) return '母带';
    if (atmos > 0) return '全景声';
  }
  if (_intOf(m['size_hires']) > 0 ||
      _intOf(m['sizehires']) > 0 ||
      _intOf(file?['size_hires']) > 0 ||
      _intOf(file?['sizehires']) > 0) {
    return 'Hi-Res';
  }

  if (_intOf(m['sizeflac']) > 0 ||
      _intOf(m['sizeape']) > 0 ||
      _intOf(file?['size_flac']) > 0 ||
      _intOf(file?['size_ape']) > 0) {
    return '无损';
  }
  if (_intOf(m['size320']) > 0 ||
      _intOf(file?['size_320mp3']) > 0 ||
      _intOf(file?['size_320']) > 0) {
    return '320K';
  }
  if (_intOf(m['size128']) > 0 ||
      _intOf(file?['size_128mp3']) > 0 ||
      _intOf(file?['size_128']) > 0) {
    return '128K';
  }
  return '';
}

/// 酷狗的音质：看三个哈希谁在。
String _kugouQuality(Map<String, Object?> m) {
  if (_strOf(m['sqhash']).isNotEmpty) return '无损';
  if (_strOf(m['320hash']).isNotEmpty) return '320K';
  if (_strOf(m['hash']).isNotEmpty) return '128K';
  return '';
}

/// 酷狗的封面：`trans_param.union_cover`，里面带一个 `{size}` 占位；缺时用专辑图兜底。
String _kugouCover(Map<String, Object?> m) {
  final tp = _mapOrNull(m['trans_param']);
  final raw = _strOf(tp?['union_cover']);
  if (raw.isNotEmpty) {
    return raw.replaceAll('{size}', '240').replaceFirst('http://', 'https://');
  }
  final albumId = _intOf(m['album_id']);
  if (albumId > 0) {
    return 'https://imge.kugou.com/soft/collection/$albumId.jpg';
  }
  return '';
}

/// QQ 的歌手是数组；多歌手用「 / 」连，与 `music_qq.dart` 里榜单那一路一致。
String _joinSingers(Object? raw) {
  if (raw is! List) return '';
  final names = <String>[];
  for (final s in raw) {
    final name = _strOf(_mapOrNull(s)?['name']);
    if (name.isNotEmpty) names.add(name);
  }
  return names.join(' / ');
}

Map<String, Object?>? _mapOrNull(Object? raw) {
  if (raw is Map) return raw.map((k, v) => MapEntry('$k', v));
  return null;
}

String _strOf(Object? raw) => raw is String ? raw.trim() : '';

int _intOf(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.round();
  if (raw is String) return int.tryParse(raw.trim()) ?? 0;
  return 0;
}

// ── 搜索页：其余四个类型的解析 ───────────────────────────────────────────
//
// 这一段全是「把各家回的那坨 JSON 摊平成 [MusicSearchRow]」。共同约定：
// 字段缺失就跳过这一条（半条残数据比没有更糟）、条数一律按 [limit] 截断
// （咪咕会无视 pageSize 硬回 20 条）、任何解析异常都往上抛给 rows() 里的
// 逐源 catch，让另外几家照常出结果。

/// 网易云的专辑：`result.albums[]`，字段 name / id / picUrl / size / artist.name。
List<MusicSearchRow> parseNeteaseAlbums(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  final out = <MusicSearchRow>[];
  for (final item in _neteaseArray(root, 'albums')) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final name = _strOf(m['name']);
    if (name.isEmpty) continue;
    final artist = _mapOrNull(m['artist']);
    final count = _intOf(m['size']);
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.album,
        source: MusicSearchSource.netease,
        id: '${_intOf(m['id'])}',
        title: name,
        subtitle: _strOf(artist?['name']),
        cover: _secure(
          _strOf(m['picUrl']).isNotEmpty
              ? _strOf(m['picUrl'])
              : _strOf(m['blurPicUrl']),
        ),
        meta: count > 0 ? '$count 首' : '',
      ),
    );
  }
  return out;
}

/// 网易云的歌手：`result.artists[]`，字段 name / id / picUrl / albumSize /
/// musicSize / alias[]（别名）。
List<MusicSearchRow> parseNeteaseArtists(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  // 网易云里有一批用户自建的「同名歌手」（如 id 122200643 的 "Jay"，别名堆了
  // 周杰伦/林俊杰/权志龙/章若楠，专辑是自建 AI 封面）。它们会跟真歌手一起
  // 出现在搜索结果里，点进去就是一张张假专辑。用户自建账号的 `accountId`
  // 非空，官方歌手没有这个字段 —— 先按「官方优先」排，再按作品量降序，
  // 保证首页第一条是真歌手；假条目仍保留（不误伤独立音乐人），只是沉下去。
  final ranked =
      <({MusicSearchRow row, bool userAccount, int songs, int albums})>[];
  for (final item in _neteaseArray(root, 'artists')) {
    final m = _mapOrNull(item);
    if (m == null) continue;
    final name = _strOf(m['name']);
    if (name.isEmpty) continue;
    final alias = <String>[];
    final raw = m['alias'];
    if (raw is List) {
      for (final a in raw) {
        final text = _strOf(a);
        if (text.isNotEmpty) alias.add(text);
      }
    }
    final albums = _intOf(m['albumSize']);
    final songs = _intOf(m['musicSize']);
    ranked.add((
      row: MusicSearchRow(
        kind: MusicSearchKind.artist,
        source: MusicSearchSource.netease,
        id: '${_intOf(m['id'])}',
        title: name,
        subtitle: alias.isEmpty ? '' : alias.join(' / '),
        cover: _secure(_strOf(m['picUrl'])),
        meta: albums > 0 ? '$albums 张专辑' : (songs > 0 ? '$songs 首歌' : ''),
      ),
      userAccount: m['accountId'] != null,
      songs: songs,
      albums: albums,
    ));
  }
  ranked.sort((a, b) {
    if (a.userAccount != b.userAccount) return a.userAccount ? 1 : -1;
    final bySongs = b.songs.compareTo(a.songs);
    return bySongs != 0 ? bySongs : b.albums.compareTo(a.albums);
  });
  return <MusicSearchRow>[for (final e in ranked.take(limit)) e.row];
}

/// QQ 的专辑 / 歌手：走 smartbox，`data.album.itemlist[]` 或
/// `data.singer.itemlist[]`。
///
/// 这是「搜索建议」级接口，服务端按热度只给 2–4 条，所以 QQ 这两栏天生比别家
/// 稀。好处是 anonymous 就能用，而 client_search_cp 那几档（t=1..5）实测全空。
List<MusicSearchRow> parseQqSmartbox(
  String body, {
  required MusicSearchKind kind,
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  final data = _mapOrNull(root?['data']);
  final key = kind == MusicSearchKind.album ? 'album' : 'singer';
  final section = _mapOrNull(data?[key]);
  final list = section?['itemlist'];
  if (list is! List) return const <MusicSearchRow>[];
  final out = <MusicSearchRow>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final name = _strOf(m['name']);
    if (name.isEmpty) continue;
    final mid = _strOf(m['mid']);
    final isAlbum = kind == MusicSearchKind.album;
    out.add(
      MusicSearchRow(
        kind: kind,
        source: MusicSearchSource.qq,
        id: '${_intOf(m['id'])}',
        mid: mid,
        title: name,
        subtitle: _strOf(m['singer']),
        cover: isAlbum && mid.isNotEmpty
            ? _qqCover(mid)
            : (mid.isEmpty
                  ? ''
                  : 'https://y.gtimg.cn/music/photo_new/T001R500x500M000$mid.jpg'),
      ),
    );
  }
  return out;
}

/// QQ 的歌单：`req.data.body.songlist.list[]`，兜底口是 `data.list[]`。
///
/// 字段是 `dissid`（歌单 id）/ `dissname` / `imgurl`（封面）/
/// `creator.name` / `songnum` / `listennum`。歌单 id 正好是
/// [QqMusicClient] 打开歌单要的 disstid，所以行上挂了 playlist，点开能听整张。
List<MusicSearchRow> parseQqPlaylists(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  final reqData = _mapOrNull(_mapOrNull(root?['req'])?['data']);
  final songlist = _mapOrNull(_mapOrNull(reqData?['body'])?['songlist']);
  final list = songlist?['list'] ?? _mapOrNull(root?['data'])?['list'];
  if (list is! List) return const <MusicSearchRow>[];
  final out = <MusicSearchRow>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final name = _strOf(m['dissname']);
    // dissid 在这个口子里是字符串（"7039749142"），_intOf 只认 num。
    final id = int.tryParse('${m['dissid'] ?? ''}') ?? _intOf(m['dissid']);
    if (name.isEmpty || id <= 0) continue;
    final creator = _mapOrNull(m['creator']);
    final author = _strOf(creator?['name']);
    final encHostUin = _strOf(creator?['encrypt_uin']);
    final cover = _secure(_strOf(m['imgurl']));
    final count = _intOf(m['song_count']);
    final songCount = count > 0 ? count : _intOf(m['songnum']);
    final plays = _intOf(m['listennum']);
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.playlist,
        source: MusicSearchSource.qq,
        id: '$id',
        title: name,
        subtitle: author,
        cover: cover,
        meta: songCount > 0
            ? '$songCount 首'
            : (plays > 0 ? compactCount(plays) : ''),
        playlist: MusicPlaylist(
          id: id,
          name: name,
          cover: cover,
          desc: author,
          trackCount: songCount,
          playCount: plays,
          source: MusicPlatform.qq,
          kind: 'playlist',
          mid: encHostUin,
        ),
      ),
    );
  }
  return out;
}

/// QQ 的歌手专辑列表：`req.data.albumList[]`。
///
/// 字段 albumMid / albumName / albumTranName / publishDate / albumType /
/// singerName。封面直接用 [_qqCover]（T002 = 专辑图），不用再打一次接口。
List<MusicSearchRow> parseQqAlbumList(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  final data = _mapOrNull(_mapOrNull(root?['req'])?['data']);
  final list = data?['albumList'];
  if (list is! List) return const <MusicSearchRow>[];
  final out = <MusicSearchRow>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final mid = _strOf(m['albumMid']);
    var name = _strOf(m['albumName']);
    if (name.isEmpty) name = _strOf(m['albumTranName']);
    if (name.isEmpty || mid.isEmpty) continue;
    final date = _strOf(m['publishDate']);
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.album,
        source: MusicSearchSource.qq,
        id: mid,
        mid: mid,
        title: name,
        subtitle: _strOf(m['singerName']),
        cover: _qqCover(mid),
        meta: date.length >= 4 ? date.substring(0, 4) : date,
      ),
    );
  }
  return out;
}

/// smartbox 里排第一的那位歌手的 mid（拿它去问专辑列表）。
String qqTopSingerMid(String smartboxBody) {
  final root = _mapOrNull(_decodeJson(smartboxBody));
  final singer = _mapOrNull(_mapOrNull(root?['data'])?['singer']);
  final list = singer?['itemlist'];
  if (list is! List) return '';
  for (final item in list) {
    final mid = _strOf(_mapOrNull(item)?['mid']);
    if (mid.isNotEmpty) return mid;
  }
  return '';
}

/// 合并两批专辑行，按标题（去空格、忽略大小写）去重，先到的优先。
///
/// 两批的 id 空间不同（smartbox 给数字 albumID、专辑列表给 albumMid），所以
/// 只能按标题认同一张专辑 —— 这里只是展示层去重，不承担「跨源同专辑」的语义。
List<MusicSearchRow> mergeAlbumRows(
  List<MusicSearchRow> first,
  List<MusicSearchRow> second,
  int limit,
) {
  final seen = <String>{};
  final out = <MusicSearchRow>[];
  for (final row in <MusicSearchRow>[...first, ...second]) {
    if (out.length >= limit) break;
    final key = row.title.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    if (!seen.add(key)) continue;
    out.add(row);
  }
  return out;
}

/// 酷狗的歌单：只认 `kind: 'special'`，因为 [KugouMusicClient] 打开歌单时
/// 非榜单就走 `/special/song?specialid=`。
List<MusicSearchRow> parseKugouPlaylists(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final out = <MusicSearchRow>[];
  for (final m in _kugouInfo(body)) {
    if (out.length >= limit) break;
    final name = _strOf(m['specialname']);
    final id = _intOf(m['specialid']);
    if (name.isEmpty || id <= 0) continue;
    final count = _intOf(m['songcount']);
    final plays = _intOf(m['playcount']);
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.playlist,
        source: MusicSearchSource.kugou,
        id: '$id',
        title: name,
        subtitle: _strOf(m['nickname']),
        cover: _kugouImage(m['imgurl']),
        meta: count > 0 ? '$count 首' : (plays > 0 ? compactCount(plays) : ''),
        playlist: MusicPlaylist(
          id: id,
          name: name,
          cover: _kugouImage(m['imgurl']),
          desc: _strOf(m['nickname']),
          trackCount: count,
          playCount: plays,
          source: MusicPlatform.kugou,
          kind: 'special',
        ),
      ),
    );
  }
  return out;
}

/// 酷狗的专辑：字段 albumid / albumname / singername / songcount / imgurl。
List<MusicSearchRow> parseKugouAlbums(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final out = <MusicSearchRow>[];
  for (final m in _kugouInfo(body)) {
    if (out.length >= limit) break;
    final name = _strOf(m['albumname']);
    final id = _intOf(m['albumid']);
    if (name.isEmpty || id <= 0) continue;
    final count = _intOf(m['songcount']);
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.album,
        source: MusicSearchSource.kugou,
        id: '$id',
        title: name,
        subtitle: _strOf(m['singername']),
        cover: _kugouImage(m['imgurl']),
        meta: count > 0 ? '$count 首' : '',
      ),
    );
  }
  return out;
}

/// 酷狗的歌手：`data` 本身就是数组，只有 singername / singerid，没有图。
List<MusicSearchRow> parseKugouArtists(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  final data = root?['data'];
  final list = data is List ? data : const <Object?>[];
  final out = <MusicSearchRow>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final name = _strOf(m['singername']);
    final id = _intOf(m['singerid']);
    if (name.isEmpty || id <= 0) continue;
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.artist,
        source: MusicSearchSource.kugou,
        id: '$id',
        title: name,
      ),
    );
  }
  return out;
}

/// 咪咕的歌曲：`songResultData.result[]`。
///
/// **没有 [MusicSearchRow.song]**：它的播放口要 `sign`，匿名拿不到
/// （`listenSong.do` 对任何 contentId 都回「暂不提供试听地址」）。所以这一栏
/// 只能看，点下去是「复制歌名去别家搜」。
List<MusicSearchRow> parseMiguSongs(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  final data = _mapOrNull(root?['songResultData']);
  final list = data?['result'];
  if (list is! List) return const <MusicSearchRow>[];
  final out = <MusicSearchRow>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final name = _strOf(m['name']);
    if (name.isEmpty) continue;
    final singers = _miguNames(m['singers']);
    final albums = _miguNames(m['albums']);
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.song,
        source: MusicSearchSource.migu,
        id: _miguIdOf(m),
        title: name,
        subtitle: albums.isEmpty ? singers : '$singers · $albums',
        cover: _miguCover(m),
      ),
    );
  }
  return out;
}

/// 咪咕的专辑：`albumResultData.result[]`。
List<MusicSearchRow> parseMiguAlbums(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  final data = _mapOrNull(root?['albumResultData']);
  final list = data?['result'];
  if (list is! List) return const <MusicSearchRow>[];
  final out = <MusicSearchRow>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final name = _strOf(m['name']);
    if (name.isEmpty) continue;
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.album,
        source: MusicSearchSource.migu,
        id: _miguIdOf(m),
        title: name,
        subtitle: _strOf(m['singer']),
        cover: _miguCover(m),
        meta: _strOf(m['publishDate']),
      ),
    );
  }
  return out;
}

/// 咪咕的歌单：走「歌单广场」的渲染树，不是关键词检索。
///
/// 树里每个叶子是一张卡片（`view: ZJ-SongList-Item`），带
/// `action: mgmusic://song-list-info?id=<resId>`、`txt`（歌单名）、
/// `img`（封面）、`txt2`（简介）。按 [keyword] 命中名字的排在前面，
/// 其余按推荐位跟在后面。
List<MusicSearchRow> parseMiguSquarePlaylists(
  String body, {
  String keyword = '',
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  final data = _mapOrNull(root?['data']);
  if (data == null) return const <MusicSearchRow>[];
  final cards = <Map<String, Object?>>[];
  void walk(Object? node) {
    if (node is Map) {
      if (_strOf(node['action']).contains('song-list-info?id=')) {
        cards.add(node.cast<String, Object?>());
      }
      for (final v in node.values) {
        walk(v);
      }
    } else if (node is List) {
      for (final v in node) {
        walk(v);
      }
    }
  }

  walk(data);
  final kw = keyword.trim().toLowerCase();
  final matched = <MusicSearchRow>[];
  final rest = <MusicSearchRow>[];
  final seen = <String>{};
  for (final m in cards) {
    final action = _strOf(m['action']);
    final at = action.indexOf('id=');
    final id = at < 0 ? '' : action.substring(at + 3).trim();
    final name = _strOf(m['txt']);
    if (id.isEmpty || name.isEmpty || !seen.add(id)) continue;
    final hit = kw.isNotEmpty && name.toLowerCase().contains(kw);
    final row = MusicSearchRow(
      kind: MusicSearchKind.playlist,
      source: MusicSearchSource.migu,
      id: id,
      title: name,
      subtitle: '咪咕歌单广场',
      cover: _secure(_strOf(m['img'])),
      meta: hit ? '命中' : '推荐',
    );
    (hit ? matched : rest).add(row);
  }
  return <MusicSearchRow>[...matched, ...rest].take(limit).toList();
}

/// 两批歌单行按 id 去重后拼接（广场分页会重复给同一张）。
List<MusicSearchRow> mergePlaylistRows(
  List<MusicSearchRow> first,
  List<MusicSearchRow> second,
  int limit,
) {
  final seen = <String>{};
  final out = <MusicSearchRow>[];
  for (final row in <MusicSearchRow>[...first, ...second]) {
    if (out.length >= limit) break;
    if (!seen.add(row.id)) continue;
    out.add(row);
  }
  return out;
}

/// 咪咕的歌手：`singerResultData.result[]`，只有 id / name。
List<MusicSearchRow> parseMiguArtists(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  final data = _mapOrNull(root?['singerResultData']);
  final list = data?['result'];
  if (list is! List) return const <MusicSearchRow>[];
  final out = <MusicSearchRow>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final name = _strOf(m['name']);
    if (name.isEmpty) continue;
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.artist,
        source: MusicSearchSource.migu,
        id: _miguIdOf(m),
        title: name,
        cover: _miguCover(m),
      ),
    );
  }
  return out;
}

/// 咪咕 PC 新口的歌曲：响应是裸数组（不是对象）。
///
/// 字段：songName / singerList[].name / album / duration 秒 /
/// img1..img3（相对路径，要补 https://d.musicapp.migu.cn）/ audioFormats。
/// 仍然不构造 [MusicSearchRow.song]：listen-url 只回元信息，没有任何 URL。
List<MusicSearchRow> parseMiguPcSongs(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _decodeJson(body);
  final list = root is List ? root : const <Object?>[];
  final out = <MusicSearchRow>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final name = _strOf(m['songName']);
    if (name.isEmpty) continue;
    final singers = _miguPcSingers(m['singerList']);
    final album = _strOf(m['album']);
    final cover = _miguPcCover(m);
    final quality = _miguPcQuality(m['audioFormats']);
    final versionNote = <String>[
      _strOf(m['subtitle']),
      _strOf(m['version']),
    ].where((s) => s.isNotEmpty).join(' / ');
    // 咪咕歌也能播：官方直链匿名不给，但 LX 音源里有 mg 通道（聆澜能出真链）。
    // 挂上 `mg:<contentId>[:<copyrightId>]` 的 rid，播放时先走 lx-mg，脚本拿不到
    // 再由 player 的 cross_source 按「歌名+歌手」去别家兜底。
    final idStr = _miguIdOf(m);
    final copyrightId = _strOf(m['copyrightId']);
    final rid = copyrightId.isEmpty ? 'mg:$idStr' : 'mg:$idStr:$copyrightId';
    // 缺 contentId 的行 rid 只剩 `mg:`，塞进队列也播不了：不挂 song，
    // 搜索页据此画成「只检索」，[_miguHits] 也不会把它当换源候选交出去。
    final song = idStr.isEmpty
        ? null
        : MusicSong(
            id: int.tryParse(idStr) ?? 0,
            name: name,
            artist: singers,
            album: album,
            cover: cover,
            seconds: _intOf(m['duration']),
            source: MusicPlatform.migu,
            rid: rid,
            quality: quality,
          );
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.song,
        source: MusicSearchSource.migu,
        id: idStr,
        title: name,
        subtitle: album.isEmpty ? singers : '$singers · $album',
        cover: cover,
        meta: _miguPcDuration(_intOf(m['duration'])),
        quality: quality,
        song: song,
        versionNote: versionNote,
      ),
    );
  }
  return out;
}

/// 咪咕 PC 新口的专辑：data.result[]。
List<MusicSearchRow> parseMiguPcAlbums(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  final data = _mapOrNull(root?['data']);
  final list = data?['result'];
  if (list is! List) return const <MusicSearchRow>[];
  final out = <MusicSearchRow>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final name = _strOf(m['name']);
    if (name.isEmpty) continue;
    final id = _strOf(m['id']);
    final cover = _miguPcItemCover(m['imgItems']);
    final playlist = MusicPlaylist(
      id: int.tryParse(id) ?? 0,
      mid: int.tryParse(id) == null ? id : '',
      name: name,
      cover: cover,
      desc: _strOf(m['singer']),
      source: MusicPlatform.migu,
      kind: 'album',
    );
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.album,
        source: MusicSearchSource.migu,
        id: id,
        title: name,
        subtitle: _strOf(m['singer']),
        cover: cover,
        meta: _strOf(m['publishDate']),
        playlist: playlist,
      ),
    );
  }
  return out;
}

/// 咪咕 PC 新口的歌手：data[]。
List<MusicSearchRow> parseMiguPcArtists(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  final list = root?['data'];
  if (list is! List) return const <MusicSearchRow>[];
  final out = <MusicSearchRow>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final name = _strOf(m['singer']);
    if (name.isEmpty) continue;
    final follow = _intOf(m['followNums']);
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.artist,
        source: MusicSearchSource.migu,
        id: _strOf(m['singerId']),
        title: name,
        subtitle: follow > 0 ? '${compactCount(follow)} 粉丝' : '',
        cover: _miguPcItemCover(m['imgs']),
      ),
    );
  }
  return out;
}

/// 咪咕 PC 新口的歌单：songListResultData.result[]。
List<MusicSearchRow> parseMiguPcPlaylists(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final root = _mapOrNull(_decodeJson(body));
  final data = _mapOrNull(root?['songListResultData']);
  final list = data?['result'];
  if (list is! List) return const <MusicSearchRow>[];
  final out = <MusicSearchRow>[];
  for (final item in list) {
    if (out.length >= limit) break;
    final m = _mapOrNull(item);
    if (m == null) continue;
    final name = _strOf(m['name']);
    final id = _strOf(m['id']);
    if (name.isEmpty || id.isEmpty) continue;
    final count = _intOf(m['musicNum']);
    final plays = _intOf(m['playNum']);
    final cover = _miguPcImage(m['musicListPicUrl']);
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.playlist,
        source: MusicSearchSource.migu,
        id: id,
        title: name,
        subtitle: '咪咕歌单',
        cover: cover,
        meta: count > 0 ? '$count 首' : (plays > 0 ? compactCount(plays) : ''),
        playlist: MusicPlaylist(
          id: int.tryParse(id) ?? 0,
          mid: int.tryParse(id) == null ? id : '',
          name: name,
          cover: cover,
          source: MusicPlatform.migu,
          kind: 'playlist',
          trackCount: count,
        ),
      ),
    );
  }
  return out;
}

/// 酷我的歌曲：`abslist[]`。MUSICRID 是 `MUSIC_474678847`，[MusicSong.rid]
/// 只留数字 —— 直链那几张 spec 的 accepts 都是 `^\\d+$`。
List<MusicSearchRow> parseKuwoSongs(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final out = <MusicSearchRow>[];
  for (final m in kuwoItems(body, 'abslist')) {
    if (out.length >= limit) break;
    final name = _kuwoText(m['NAME'] ?? '');
    if (name.isEmpty) continue;
    final target = _digitsOf(_kuwoText(m['DC_TARGETID'] ?? ''));
    final rid = target.isNotEmpty
        ? target
        : _digitsOf(_kuwoText(m['MUSICRID'] ?? ''));
    if (rid.isEmpty) continue;
    final artist = _kuwoText(m['ARTIST'] ?? '');
    final album = _kuwoText(m['ALBUM'] ?? '');
    final seconds = _intOf(_kuwoText(m['DURATION'] ?? ''));
    final rawScore = _kuwoText(m['SCORE100'] ?? '');
    final parsedScore = num.tryParse(rawScore);
    final int? score = parsedScore?.round().clamp(0, 100);
    final song = MusicSong(
      id: _intOf(rid),
      name: name,
      artist: artist,
      album: album,
      seconds: seconds,
      source: MusicPlatform.kuwo,
      rid: rid,
    );
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.song,
        source: MusicSearchSource.kuwo,
        id: rid,
        title: name,
        subtitle: artist,
        meta: song.lengthLabel,
        quality: _kuwoQuality(_kuwoText(m['FORMATS'] ?? '')),
        song: song,
        popularity: score,
        versionNote: _kuwoText(m['SUBTITLE'] ?? ''),
      ),
    );
  }
  return out;
}

/// 酷我的歌单：也走 `abslist`（DC_TARGETTYPE = songlist）。
///
/// 不挂 [MusicSearchRow.playlist]：酷我没有可用的「按 id 拉歌单」接口
/// （[musicClientFor] 会抛），挂上去只会得到一个点开就报错的行。
List<MusicSearchRow> parseKuwoPlaylists(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final out = <MusicSearchRow>[];
  for (final m in kuwoItems(body, 'abslist')) {
    if (out.length >= limit) break;
    final name = _kuwoText(m['name'] ?? '');
    final id = _kuwoText(m['DC_TARGETID'] ?? '');
    if (name.isEmpty || id.isEmpty) continue;
    final count = _intOf(_kuwoText(m['songnum'] ?? ''));
    final cover = _secure(
      _kuwoText(_kuwoFirst(m, const <String>['hts_pic', 'pic', 'img'])),
    );
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.playlist,
        source: MusicSearchSource.kuwo,
        id: id,
        title: name,
        subtitle: _kuwoText(m['nickname'] ?? ''),
        cover: cover,
        meta: count > 0 ? '$count 首' : '',
        playlist: MusicPlaylist(
          id: int.tryParse(id) ?? 0,
          mid: int.tryParse(id) == null ? id : '',
          name: name,
          cover: cover,
          desc: _kuwoText(m['nickname'] ?? ''),
          source: MusicPlatform.kuwo,
          kind: 'playlist',
          trackCount: count,
        ),
      ),
    );
  }
  return out;
}

/// 酷我的专辑：`albumlist[]`。
List<MusicSearchRow> parseKuwoAlbums(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final out = <MusicSearchRow>[];
  for (final m in kuwoItems(body, 'albumlist')) {
    if (out.length >= limit) break;
    final name = _kuwoFirst(m, const <String>['name', 'albumname', 'title']);
    final id = _kuwoText(m['albumid'] ?? '');
    if (name.isEmpty || id.isEmpty) continue;
    final count = _intOf(_kuwoFirst(m, const <String>['musiccnt', 'songnum']));
    final title = _kuwoText(name);
    final artist = _kuwoText(m['artist'] ?? '');
    final cover = _secure(
      _kuwoText(_kuwoFirst(m, const <String>['hts_img', 'img', 'pic'])),
    );
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.album,
        source: MusicSearchSource.kuwo,
        id: id,
        title: title,
        subtitle: artist,
        cover: cover,
        meta: count > 0 ? '$count 首' : '',
        playlist: MusicPlaylist(
          id: int.tryParse(id) ?? 0,
          mid: int.tryParse(id) == null ? id : '',
          name: title,
          cover: cover,
          desc: artist,
          source: MusicPlatform.kuwo,
          kind: 'album',
          trackCount: count,
        ),
      ),
    );
  }
  return out;
}

/// 酷我的歌手：`abslist[]`，图片是 `BASEPICPATH + PICPATH`（相对路径）。
List<MusicSearchRow> parseKuwoArtists(
  String body, {
  int limit = kMusicSearchLimit,
}) {
  final out = <MusicSearchRow>[];
  final base = _kuwoText(_kuwoRootValue(body, 'BASEPICPATH') ?? '');
  for (final m in kuwoItems(body, 'abslist')) {
    if (out.length >= limit) break;
    final name = _kuwoText(m['ARTIST'] ?? '');
    final id = _kuwoText(m['ARTISTID'] ?? '');
    if (name.isEmpty || id.isEmpty) continue;
    final pic = _kuwoText(m['PICPATH'] ?? '');
    final albums = _intOf(_kuwoText(m['ALBUMNUM'] ?? ''));
    final songs = _intOf(_kuwoText(m['SONGNUM'] ?? ''));
    out.add(
      MusicSearchRow(
        kind: MusicSearchKind.artist,
        source: MusicSearchSource.kuwo,
        id: id,
        title: name,
        subtitle: _kuwoText(m['COUNTRY'] ?? ''),
        cover: pic.isEmpty
            ? ''
            : _secure('$base$pic')
                  .replaceAll(RegExp(r'/starheads/\d+/'), '/starheads/500/'),
        meta: albums > 0 ? '$albums 张专辑' : (songs > 0 ? '$songs 首歌' : ''),
      ),
    );
  }
  return out;
}

/// 酷我的响应不是 JSON，是单引号 JS 字面量：
/// `{'abslist':[{'NAME':'花海','MUSICRID':'MUSIC_474678847',...}],'TOTAL':'1'}`。
///
/// 键自己也带单引号，所以既不能 jsonDecode，也不能 `indexOf('abslist:[')`；
/// 这里按「找到键名 → 跳到后面的 '[' → 配平括号切出数组」，再把数组里每个
/// 顶层 `{...}` 切成一张表。字符串里的括号与引号会被跳过，所以 NAME 里带
/// `(Live)` 或转义单引号也不会切歪。
List<Map<String, String>> kuwoItems(String body, String key) {
  final array = _kuwoArray(body, key);
  if (array == null || array.isEmpty) return const <Map<String, String>>[];
  final out = <Map<String, String>>[];
  var depth = 0;
  var start = -1;
  var quote = '';
  for (var i = 0; i < array.length; i++) {
    final ch = array[i];
    if (quote.isNotEmpty) {
      if (ch == '\\') {
        i++;
      } else if (ch == quote) {
        quote = '';
      }
      continue;
    }
    if (ch == "'" || ch == '"') {
      quote = ch;
    } else if (ch == '{') {
      if (depth == 0) start = i;
      depth++;
    } else if (ch == '}') {
      depth--;
      if (depth == 0 && start >= 0) {
        out.add(_kuwoFields(array.substring(start, i + 1)));
        start = -1;
      }
    }
  }
  return out;
}

/// 切出 `key` 对应的数组（含中括号）。
String? _kuwoArray(String body, String key) {
  var from = 0;
  while (true) {
    final at = body.indexOf(key, from);
    if (at < 0) return null;
    var i = at + key.length;
    while (i < body.length &&
        (body[i] == "'" || body[i] == '"' || body[i] == ' ')) {
      i++;
    }
    if (i < body.length && (body[i] == ':' || body[i] == '=')) {
      i++;
      while (i < body.length && body[i] != '[' && body[i] != '{') {
        i++;
      }
      if (i < body.length && body[i] == '[') {
        return _balanced(body, i, '[', ']');
      }
    }
    from = at + key.length;
  }
}

/// 从 `open` 开始配平到对应的 `close`，跳过字符串里的括号。
String? _balanced(String text, int start, String open, String close) {
  var depth = 0;
  var quote = '';
  for (var i = start; i < text.length; i++) {
    final ch = text[i];
    if (quote.isNotEmpty) {
      if (ch == '\\') {
        i++;
      } else if (ch == quote) {
        quote = '';
      }
      continue;
    }
    if (ch == "'" || ch == '"') {
      quote = ch;
    } else if (ch == open) {
      depth++;
    } else if (ch == close) {
      depth--;
      if (depth == 0) return text.substring(start + 1, i);
    }
  }
  return null;
}

/// 一个 JS 对象字面量 → 键值表（键统一大写化由调用方自己决定，这里原样）。
Map<String, String> _kuwoFields(String object) {
  final out = <String, String>{};
  var i = 0;
  while (i < object.length) {
    // 跳过分隔符与空白，读键。
    while (i < object.length && ',{ \n\r\t'.contains(object[i])) {
      i++;
    }
    if (i >= object.length || object[i] == '}') break;
    final quote = (object[i] == "'" || object[i] == '"') ? object[i] : '';
    if (quote.isNotEmpty) i++;
    final key = StringBuffer();
    while (i < object.length &&
        (quote.isEmpty ? object[i] != ':' : object[i] != quote)) {
      key.write(object[i]);
      i++;
    }
    if (i < object.length) i++;
    while (i < object.length && (object[i] == ':' || object[i] == ' ')) {
      i++;
    }
    if (key.isEmpty) continue;
    // 读值：字符串剥引号，其他原样读到逗号 / 收尾括号为止。
    if (i < object.length && (object[i] == "'" || object[i] == '"')) {
      final q = object[i++];
      final value = StringBuffer();
      while (i < object.length) {
        final ch = object[i];
        if (ch == '\\' && i + 1 < object.length) {
          // 酷我的 JS 字面量里带 \u0026 这类转义（艺人名 派伟俊\u0026周杰伦），
          // 早先只 write 反斜杠后面那一个字符，结果剩下一个裸的 u0026。
          final next = object[i + 1];
          if (next == 'u' && i + 5 < object.length) {
            final code = int.tryParse(
              object.substring(i + 2, i + 6),
              radix: 16,
            );
            if (code != null) {
              value.writeCharCode(code);
              i += 6;
              continue;
            }
          }
          value.write(next);
          i += 2;
          continue;
        }
        if (ch == q) {
          i++;
          break;
        }
        value.write(ch);
        i++;
      }
      out[key.toString()] = value.toString();
    } else {
      final value = StringBuffer();
      var depth = 0;
      while (i < object.length) {
        final ch = object[i];
        if (ch == '{' || ch == '[') depth++;
        if (ch == '}' || ch == ']') {
          if (depth == 0) break;
          depth--;
        }
        if (ch == ',' && depth == 0) break;
        value.write(ch);
        i++;
      }
      out[key.toString()] = value.toString().trim();
    }
  }
  return out;
}

/// 顶层某个标量（酷我把 `BASEPICPATH` 放在 abslist 外面）。
String? _kuwoRootValue(String body, String key) {
  final at = body.indexOf(key);
  if (at < 0) return null;
  var i = at + key.length;
  while (i < body.length &&
      (body[i] == "'" || body[i] == '"' || body[i] == ' ')) {
    i++;
  }
  if (i < body.length && (body[i] == ':' || body[i] == '=')) i++;
  while (i < body.length && body[i] == ' ') {
    i++;
  }
  if (i >= body.length) return null;
  final q = body[i];
  if (q != "'" && q != '"') {
    final end = body.indexOf(',', i);
    return body.substring(i, end < 0 ? body.length : end).trim();
  }
  final end = body.indexOf(q, i + 1);
  return end < 0 ? null : body.substring(i + 1, end);
}

String _kuwoText(String raw) => decodeKuwoText(raw);

String _kuwoFirst(Map<String, String> m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v != null && v.trim().isNotEmpty) return v;
  }
  return '';
}

/// 酷我的音质：FORMATS 是 `AAC48|MP3128|MP3H|...` 这种竖线分隔的能力清单。
String _kuwoQuality(String formats) {
  if (formats.isEmpty) return '';
  if (formats.contains('FLAC')) return '无损';
  if (formats.contains('MP3H')) return '320K';
  if (formats.contains('MP3128')) return '128K';
  return '';
}

/// 只留数字（`MUSIC_474678847` → `474678847`）。
String _digitsOf(String raw) {
  final buffer = StringBuffer();
  for (final ch in raw.split('')) {
    if (ch.codeUnitAt(0) >= 0x30 && ch.codeUnitAt(0) <= 0x39) buffer.write(ch);
  }
  return buffer.toString();
}

Object? _decodeJson(String body) {
  if (body.isEmpty) return null;
  try {
    return jsonDecode(body);
  } catch (_) {
    return null;
  }
}

/// 网易云的 `result.<key>` 数组。
List<Object?> _neteaseArray(Map<String, Object?>? root, String key) {
  final result = _mapOrNull(root?['result']);
  final raw = result?[key] ?? root?[key];
  return raw is List ? raw : const <Object?>[];
}

/// 酷狗的 `data.info[]`（个别接口把数组直接挂在 data 上）。
List<Map<String, Object?>> _kugouInfo(String body) {
  final root = _mapOrNull(_decodeJson(body));
  final data = root?['data'];
  final raw = data is List ? data : _mapOrNull(data)?['info'];
  if (raw is! List) return const <Map<String, Object?>>[];
  final out = <Map<String, Object?>>[];
  for (final item in raw) {
    final m = _mapOrNull(item);
    if (m != null) out.add(m);
  }
  return out;
}

/// 酷狗的图：`imgurl` 里有 `{size}` 占位。
String _kugouImage(Object? raw) {
  final url = _strOf(raw);
  if (url.isEmpty) return '';
  return _secure(url.replaceAll('{size}', '240'));
}

/// 咪咕的 id：优先 contentId，其次 id。
String _miguIdOf(Map<String, Object?> m) {
  final content = _strOf(m['contentId']);
  return content.isNotEmpty ? content : _strOf(m['id']);
}

/// 咪咕的图片：`imgItems[]` 里挑一张（01 是大图）。
String _miguCover(Map<String, Object?> m) {
  final items = m['imgItems'];
  if (items is! List || items.isEmpty) return '';
  final first = _mapOrNull(items.first);
  return _secure(_strOf(first?['img']));
}

/// 咪咕的 `singers[]` / `albums[]`：都取 name 拼成「、」。
String _miguNames(Object? raw) {
  if (raw is! List) return '';
  final names = <String>[];
  for (final item in raw) {
    final name = _strOf(_mapOrNull(item)?['name']);
    if (name.isNotEmpty) names.add(name);
  }
  return names.join('、');
}

/// 咪咕 PC 接口的图：img1..img3 是相对路径，补上媒体域名再用。
String _miguPcImage(Object? raw) {
  var url = _strOf(raw);
  if (url.isEmpty) return '';
  if (url.startsWith('/')) url = 'https://d.musicapp.migu.cn$url';
  return _secure(url);
}

String _miguPcItemCover(Object? items) {
  if (items is! List || items.isEmpty) return '';
  return _miguPcImage(_mapOrNull(items.first)?['img']);
}

String _miguPcCover(Map<String, Object?> m) {
  for (final key in const <String>['img1', 'img2', 'img3']) {
    final url = _miguPcImage(m[key]);
    if (url.isNotEmpty) return url;
  }
  return _miguPcItemCover(m['imgItems']);
}

String _miguPcSingers(Object? raw) {
  if (raw is! List) return '';
  final names = <String>[];
  for (final item in raw) {
    final name = _strOf(_mapOrNull(item)?['name']);
    if (name.isNotEmpty) names.add(name);
  }
  return names.join('、');
}

String _miguPcDuration(int seconds) {
  if (seconds <= 0) return '';
  final m = seconds ~/ 60;
  final s = (seconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// audioFormats[].formatType 从高到低是 ZPLY / ZQ24 / SQ / Z3D / HQ / PQ。
String _miguPcQuality(Object? raw) {
  if (raw is! List) return '';
  var rank = 0;
  var label = '';
  for (final item in raw) {
    final type = _strOf(_mapOrNull(item)?['formatType']);
    final int r = switch (type) {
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
      label = switch (type) {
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
  return label;
}

/// http 图在 Android 9+ 上会被明文策略拦掉，能换就换。
String _secure(String url) => secureImageUrl(url);

/// 歌手搜索的收口：只保留与关键词指向同一个人的条目。
///
/// 网易云/QQ 的歌手检索是模糊匹配，搜「周杰伦」会把名字里带这三个字的翻唱号、
/// 以及别名堆了一串明星的用户自建号一起返回。规则：
/// 1. 标题（歌手名）包含关键词的优先；有标题命中时，中文关键词就只留标题命中的
///    —— 搜周杰伦不会再出现林俊杰。
/// 2. 纯英文关键词额外允许「别名命中」（Jay → 周杰伦，副标里有 Jay Chou），
///    否则英文名根本搜不到中文名歌手。
/// 3. 一个标题命中都没有时退到别名命中；再没有就原样返回（关键词可能只是错字）。
List<MusicSearchRow> filterArtistRows(
  List<MusicSearchRow> rows,
  String keyword,
) {
  final kw = keyword.trim().toLowerCase();
  if (kw.isEmpty || rows.isEmpty) return rows;
  bool titleHit(MusicSearchRow r) => r.title.toLowerCase().contains(kw);
  bool aliasHit(MusicSearchRow r) => r.subtitle.toLowerCase().contains(kw);
  final titleHits = <MusicSearchRow>[
    for (final r in rows)
      if (titleHit(r)) r,
  ];
  if (titleHits.isNotEmpty) {
    final ascii = RegExp(r'^[\x00-\x7F]+$').hasMatch(kw);
    if (!ascii) return titleHits;
    return <MusicSearchRow>[
      for (final r in rows)
        if (titleHit(r) || aliasHit(r)) r,
    ];
  }
  final aliasHits = <MusicSearchRow>[
    for (final r in rows)
      if (aliasHit(r)) r,
  ];
  return aliasHits.isNotEmpty ? aliasHits : rows;
}
