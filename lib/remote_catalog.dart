import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'echo_categories.dart';
import 'models.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// 回声（m.mekui.com）远程目录：搜索 + 整本集表。
///
/// 这两个接口一直都在，飞鸟/听友那类壳子调的就是它们，只是本应用早期只接了
/// 「已知一本书 → 取直链」的那一个（act=wapseries&mod=movie），于是搜索只能
/// 在 `assets/audio_db.json` 里那十几本硬编码书目里打转。
///
///   GET /api/search/ecms?page=1&pageSize=20&keyword=KW
///       → data.total / data.list[]，每条含 id、title、player（演播者）、
///         playadmin（作者）、titlepic（封面）、moviesay（简介）、classid
///   GET /ecmsapi/index.php?mod=movie&act=movielist&id=BOOK&page=1&pagesize=100
///       → data.count（总集数）/ data.moielist[]（注意字段名就是少一个 v）
///
/// 集表里每集的 rid 直接拼成 bookId:movieId，正是 MekuiEndpoints.resolve
/// 期望的格式 —— 所以搜到的书能原地接入现有播放链路。
/// ─────────────────────────────────────────────────────────────────────────────

class RemoteBook {
  /// 源标识：回声。
  static const echo = 'echo';

  /// 源标识：酷我。
  static const kuwo = 'kuwo';

  /// 源标识：酷我听书（tingshu.kuwo.cn）。
  ///
  /// 和 [kuwo] 不是一回事：音乐站的专辑库只有零星搬运（单田芳 6 张），
  /// 听书站是专门的有声书库（单田芳 251 部、白眉大侠 30 部），曲艺覆盖高一个
  /// 数量级。两者播放链路同源（纯数字 rid），所以只差一个源标记。
  static const kuwoTs = 'kwts';

  /// 源标识：蜻蜓 FM（webapi.qtfm.cn）。
  ///
  /// 和前三个源不是一类：它是播客电台起家，但评书/有声小说的专辑库很可观
  /// （实测《白眉大侠》一搜 5 张专辑，其中 290 集、320 集两张都是整本）。
  /// 接口全匿名，连签名都不需要，比回声还好接 —— 代价是音频是 24kbps 的 m4a，
  /// 单回 2–4MB，音质不如回声的母带。
  static const qtfm = 'qtfm';

  /// 源标识：哔哩哔哩。
  ///
  /// 和前四个源都不同：B 站没有有声书类目，一本书就是「一个视频 / 一个合集」，
  /// **分 P 即回目**（一个 cid 一条音轨），rid 拼成 `bili:BV号:cid`。
  /// 搜索靠标题特征词 + 时长门槛过滤掉剪辑与漫推（见 BiliCatalog.isAudiobook），
  /// 所以搜出来的数量比其他源少，但都是能连着听的整本。
  /// 音轨地址挑身份：必须带桌面网页的 Referer + UA 才拉得动。
  static const bili = 'bili';

  /// 源标识：七八听书（www.ting78.com）。
  ///
  /// 它的书是「一页铺全部回目」的 CMS，播放页 HTML 里直接给 xmcdn 的 m4a；
  /// 搜索走站方 RSS 本地索引（站内 search.php 有图片验证码）。
  static const t78 = 't78';

  /// 源标识：QQ 音乐（听歌）。
  ///
  /// 和网易云一样是「一首歌一条音轨」。播放走官方 vkey 直连（不借别的平台）：
  /// rid 只靠 mid 换链，形如 `qq:<base64url>`，里面另外带的歌名/歌手/时长是
  /// 给 LX 的 tx 脚本用的。匿名只给免费歌的 128K，会员档要登录。
  static const qq = 'qq';

  /// 源标识：酷狗（听歌）。
  ///
  /// 酷狗自己就放匿名直链（`getSongInfo.php?cmd=playInfo&hash=`），所以 rid
  /// 只需要装 hash，形如 `kg:<md5>`，换链零搜索。
  static const kugou = 'kg';

  /// 源标识：酷我音乐（听歌）。
  ///
  /// 和 [kuwo]（'kuwo'，酷我专辑）不是一回事：那个是「一张专辑多回」的听书
  /// 目录，这个是搜索页搜出来的单曲。两者播放链路同源（纯数字 rid），
  /// 差别只在身份标记 —— 混用会让 isMusicBook 把相声专辑当成一首歌。
  static const kuwoMusic = 'kw';

  /// 源标识：咪咕音乐（听歌）。
  ///
  /// 不能漏：这个值就是 [MusicSong.toRemote] 里写进来的 `sourceId`。以前这张
  /// 表没有它，于是 migu 的歌全掉到 `_ => 回声` 分支 —— 本地 id 首字母成了 e、
  /// 界面按 id 反查也认成回声，播放页「音质」胶囊就会写成「回声」。
  static const migu = 'mg';

  /// 源标识：自建库（Subsonic / Navidrome 一类服务端）。
  ///
  /// 和前面五个都不同：目录和音轨都在用户自己的机器上，所以它既没有搜索接口
  /// 要适配、也不靠风控签名活着 —— 只在设置里配过一次地址之后才存在。
  /// rid 形如 `sub:<songId>`，本地书 id 是 `s<albumId>`。
  static const subsonic = 'subsonic';

  /// 源标识：网易云单曲（听歌）。
  ///
  /// 和前面六个不是一类：那些都是「一本书多回」，这里是「一首歌一条音轨」。
  /// 接进来是为了让同一个 App 既能听书也能听歌（用户 2026-10-27 的要求），
  /// 所以一首歌当成单集专辑走同一条播放链路，rid 形如 `wy:<歌曲id>`。
  /// 搜索走网易云旧 web 接口，换直链走 GT Music 内置音源脚本的换链服务。
  static const netease = 'wy';

  /// 源标识：插件（用户自建/远程下发的音源脚本）。
  ///
  /// 与写死链路不同，这类源的直链可能每次换链都带不同的动态请求头，
  /// 本地 id 前缀用 `f`，避免和其它源的 albumid 撞车。
  static const String mf = 'mf';

  final String id; // 回声 bookId / 酷我 albumid
  final String title;
  final String artist; // player 字段：演播者
  final String author; // playadmin 字段：作者
  final String cover; // titlepic
  final String desc; // moviesay
  /// 回声的 classid 原值（**子栏目**号，不是顶级栏目号）。酷我/酷我听书没有
  /// 这个字段，恒为空串。
  final String categoryId;
  final String sourceId; // echo / kuwo
  final int episodeCount; // 酷我 musiccnt；回声未知时为 0

  /// 源站自己的热度，原样搬运，不做换算：
  /// 回声给 `onclick`（站内点击量，如《三体》48665），
  /// 酷我听书给 `playCnt`（播放量，如单田芳《乱世枭雄》35078649）。
  ///
  /// 两个量纲不同，但都是源站真实统计，所以首页榜单按它降序排就够了 —— 不做
  /// 跨源归一化（那等于我替源站编一个换算率）。取不到就是 0，排在热度之后，
  /// 由集数做次序键。
  ///
  /// 酷我音乐站的 `PLAYCNT` 不采信：同一批专辑只报 107 这类两位数，语义与量纲
  /// 都和听书的 `playCnt` 对不上，混进排序会把音乐站的书全压到底部。
  final int heat;

  /// 单集专辑里那一集自己的名字（albuminfo 的 `songname`，已剥壳）。
  ///
  /// 源站把热门单段音频也单独做成「专辑」：实测《郭德纲于谦超清相声伴眠专享》
  /// 只有 1 回（66 分 49 秒，内容是《大上寿》带返场），却挂着 5796 万播放。
  /// 这类条目上，专辑名是编辑起的标题，真正的名字在这里。合集恒为空串 ——
  /// 合集没有「那一集」。
  ///
  /// 只有 [isSingle] 的书才值得去补（要多打一次 albuminfo），见
  /// [KuwoCatalog.fetchSingleTrack]。
  final String trackTitle;

  /// [trackTitle] 那一集的时长（秒），取不到为 0。
  final int trackSeconds;

  /// B 站搜索结果的发布时间（Unix 秒）。其它源没有这个字段，恒为 0。
  /// 只在 B 站结果上有值，界面拿它显示年月日（配合「按时间排序」）。
  final int publishedAt;

  /// 单集音乐（网易云 / QQ / 酷狗）的播放标识，形如 `wy:123`、`qq:<b64>`、
  /// `kg:<hash>`。
  ///
  /// 为什么书不需要它、歌需要：书本的 rid 是源站自己的编号，能从 [id] 现场
  /// 拼回来（回声是 `bookId:movieId`、酷我是纯数字）；歌就有三种拼法，而
  /// QQ 那一种还得带上「歌名 + 歌手」才好回落到酷我。所以让来源自己把 rid
  /// 装进来，别在播放器里对着一堆 if 猜。空串 = 老数据，按 [sourceId] 兜底
  /// 重算（见 `musicBookOfRemote`）。
  final String rid;

  /// 是不是「单集专辑」（源站只知道一条音轨）。
  ///
  /// 只对酷我听书可信：它的搜索响应带 `songTotal`。回声的搜索响应没有集数
  /// 字段（[episodeCount] 恒 0），所以回声书永远不会被误判成单集。
  bool get isSingle => episodeCount == 1;

  RemoteBook copyWith({
    String? trackTitle,
    int? trackSeconds,
    int? publishedAt,
  }) => RemoteBook(
    id: id,
    title: title,
    artist: artist,
    author: author,
    cover: cover,
    desc: desc,
    categoryId: categoryId,
    sourceId: sourceId,
    episodeCount: episodeCount,
    heat: heat,
    trackTitle: trackTitle ?? this.trackTitle,
    trackSeconds: trackSeconds ?? this.trackSeconds,
    publishedAt: publishedAt ?? this.publishedAt,
    rid: rid,
  );

  const RemoteBook({
    required this.id,
    required this.title,
    required this.artist,
    required this.author,
    required this.cover,
    required this.desc,
    required this.categoryId,
    this.sourceId = echo,
    this.episodeCount = 0,
    this.heat = 0,
    this.trackTitle = '',
    this.trackSeconds = 0,
    this.publishedAt = 0,
    this.rid = '',
  });

  /// 源站栏目名 —— 源站自己的分类，不是检索词。
  ///
  /// [categoryId] 是子栏目号（例如 42 属于评书），过 [EchoCategories.nameOf]
  /// 反查一次才得到顶级栏目名。酷我/酷我听书没有分类字段，恒为空串；调用方拿到
  /// 空串就不显示分类，别拿关键词冒充。
  String get category => EchoCategories.nameOf(categoryId);

  /// 界面上的源标记（行尾小字）。
  String get sourceLabel => switch (sourceId) {
    kuwo => '酷我',
    kuwoTs => '酷我听书',
    qtfm => '蜻蜓',
    bili => 'B站',
    t78 => '七八听书',
    subsonic => '自建库',
    netease => '网易云',
    qq => 'QQ音乐',
    kugou => '酷狗',
    kuwoMusic => '酷我音乐',
    migu => '咪咕音乐',
    mf => '插件',
    _ => '回声',
  };

  factory RemoteBook.fromJson(Map<String, dynamic> j) => RemoteBook(
    id: '${j['id'] ?? ''}',
    title: '${j['title'] ?? ''}'.trim(),
    artist: prettyArtist('${j['player'] ?? ''}'),
    author: '${j['playadmin'] ?? ''}'.trim(),
    cover: '${j['titlepic'] ?? ''}'.trim(),
    desc: '${j['moviesay'] ?? ''}'.trim(),
    categoryId: '${j['classid'] ?? ''}'.trim(),
    heat: int.tryParse('${j['onclick'] ?? ''}') ?? 0,
  );

  /// 远程书在本地库里的 id。按源加前缀（e=回声，k=酷我，t=酷我听书，q=蜻蜓，
  /// v=B站，s=自建库），既不会和内建的 b1..b15 撞车，也不会让两个源的
  /// albumid 互相顶掉。
  String get localId => switch (sourceId) {
    kuwo => 'k$id',
    kuwoTs => 't$id',
    qtfm => 'q$id',
    bili => 'v$id',
    t78 => 'x$id',
    subsonic => 's$id',
    netease => 'w$id',
    qq => 'n$id',
    kugou => 'g$id',
    kuwoMusic => 'u$id',
    migu => 'm$id',
    mf => 'f$id',
    _ => 'e$id',
  };

  /// 反过来读：本地 id 的首字母说的才是「这本书现在到底归哪一家」。
  ///
  /// 历史的 sourceId 是落盘值，旧版本写错过（网易云的 'w' 曾经没进前缀表，
  /// 全被记成回声），而本地 id 是由源站 id 现场拼的、改不了。所以开书时
  /// 认 id 前缀优先，落盘字段只在前缀读不出来时兜底。
  /// 内建的 b1..b15 没有前缀语义，返回 null 交给调用方原样用。
  static String? sourceOfLocalId(String localId) {
    if (localId.isEmpty) return null;
    return switch (localId[0]) {
      'e' => echo,
      'k' => kuwo,
      't' => kuwoTs,
      'q' => qtfm,
      'v' => bili,
      'x' => t78,
      's' => subsonic,
      'w' => netease,
      'n' => qq,
      'g' => kugou,
      'u' => kuwoMusic,
      'm' => migu,
      'f' => mf,
      _ => null,
    };
  }
}

class RemoteCatalog {
  RemoteCatalog(this._client);

  final HttpClient _client;

  static const base = 'https://m.mekui.com';

  /// 签名口实测 0.9s 就回来；搜索/集表都是普通查询，给 6s 足够。
  static const _timeout = Duration(seconds: 6);

  static const _ua =
      'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  /// 关键词搜全书目。失败抛 [RemoteCatalogException]，由调用方降级成「只显示本地」。
  Future<List<RemoteBook>> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final uri = Uri.parse(
      '$base/api/search/ecms?page=$page&pageSize=$pageSize'
      '&keyword=${Uri.encodeQueryComponent(kw)}',
    );
    final map = await _getJson(uri);
    final data = map['data'];
    if (data is! Map) return const [];
    final list = data['list'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => RemoteBook.fromJson(e.cast<String, dynamic>()))
        .where((b) => b.id.isNotEmpty && b.title.isNotEmpty)
        .toList(growable: false);
  }

  /// 拉整本集表，拼成可直接喂给播放器的 [BookAudio]。
  Future<BookAudio> loadBook(RemoteBook book) async {
    final episodes = <Map<String, dynamic>>[];
    var page = 1;
    int? total;
    while (true) {
      final uri = Uri.parse(
        '$base/ecmsapi/index.php?mod=movie&act=movielist'
        '&id=${book.id}&page=$page&pagesize=100',
      );
      final map = await _getJson(uri);
      final data = map['data'];
      if (data is! Map) break;
      total ??= int.tryParse('${data['count'] ?? ''}');
      final rows = data['moielist'];
      if (rows is! List || rows.isEmpty) break;
      for (final row in rows.whereType<Map>()) {
        final movieId = '${row['id'] ?? ''}';
        if (movieId.isEmpty) continue;
        episodes.add({
          'index': episodes.length + 1,
          'rid': '${book.id}:$movieId',
          'name': '${row['title'] ?? ''}'.trim(),
          'duration': 0,
        });
      }
      if (total != null && episodes.length >= total) break;
      if (page >= 60) break; // 保险丝：真有 6000 集也不会打到天荒地老
      page++;
    }
    if (episodes.isEmpty) {
      throw const RemoteCatalogException('这本书在源站没有可取的回目');
    }
    return BookAudio.fromJson(book.localId, {
      'title': book.title,
      'artist': book.artist,
      'total': episodes.length,
      'cover': book.cover,
      'episodes': episodes,
    });
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final req = await _client.getUrl(uri).timeout(_timeout);
    req.headers
      ..set(HttpHeaders.userAgentHeader, _ua)
      ..set(HttpHeaders.refererHeader, '$base/')
      ..set(HttpHeaders.acceptHeader, 'application/json,*/*');
    final resp = await req.close().timeout(_timeout);
    final body = await utf8.decodeStream(resp).timeout(_timeout);
    final map = jsonDecode(body);
    if (map is! Map<String, dynamic>) {
      throw const RemoteCatalogException('源站返回的不是 JSON 对象');
    }
    return map;
  }

  void dispose() {
    try {
      _client.close(force: true);
    } catch (_) {
      // flutter_test 注入的 _MockHttpClient 不接受带参数的 close，忽略即可。
    }
  }
}

class RemoteCatalogException implements Exception {
  final String message;
  const RemoteCatalogException(this.message);
  @override
  String toString() => '在线书目：$message';
}
