import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';
import 'music_lyrics.dart';
import 'music_platform.dart';
import 'music_quality.dart';
import 'remote_catalog.dart';
import 'source.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// 网易云单曲：让听书的应用也能听歌。
///
/// 听书这条路是「专辑 → 多集 → 每集一条 mp3」；音乐恰恰相反，是「一首歌 = 一条
/// 音轨」。所以接入方式不是再造一套播放器，而是把一首歌当成**单集专辑**塞进
/// 现有模型：[BookAudio] 的 total 恒 1、episodes 只有一条，rid 用 `wy:<id>`。
/// 这样书库、播放页、进度、边听边缓存、下载队列全都白拿。
///
/// 两条腿：
///   1. 搜歌 —— 网易云旧 web 接口（匿名可打，实测 200）：
///        GET  http://music.163.com/api/search/get/web?s=KW&type=1&offset=0&limit=30
///        GET  http://music.163.com/api/song/detail/?ids=[id1,id2]
///      搜索结果**不带封面**，只有 album.picId，所以封面要再打一次详情批量取
///      album.picUrl（一次 20 个 id 也就 6KB）。
///   2. 换直链 —— 借 GT Music（洛雪内核）里那条明文音源脚本的接口：
///        POST https://c.wwwweb.top/music/url
///        headers: X-Api-Key / Content-Type: application/json
///        body:    `{"source":"wy","musicId":"<id>","quality":"flac"}`
///      返回 `{"code":200,"url":"http://m801.music.126.net/..."}`。
///      它只做 musicUrl 一件事（没有搜索），所以搜索必须我们自己实现 —— 这也
///      正合适：搜索接口无鉴权，换链接口才需要 key。
///
///   3. 歌词 —— 网易云旧 web 歌词接口（匿名可打，实测 200）：
///        GET http://music.163.com/api/song/lyric?os=pc&id=ID&lv=-1&kv=-1&tv=-1
///      回 `lrc.lyric`（整行 LRC）与 `tlyric.lyric`（译文）。酷我 / 蜻蜓那些
///      听书源没有这个词条，所以听书侧仍然是「暂无歌词」——这话是真的，不是
///      界面偷懒。
///
/// 顺便记一条实测结论：GT Music 里那六条音源脚本（ikun / 聆澜 / 长青 / fish /
/// 墨澜 / 念心）在 LX 里**全都只声明 `musicUrl`，没有一条声明 `lyric`**。
/// 洛雪的歌词从来不是源脚本给的，是客户端内置 sdk 按 musicId 自己取的 —— 所以
/// 我们照抄的是这个思路：歌词单独问、与拿直链完全解耦。
///
/// 边界：这条链路只服务网易云（source=wy）。酷我/QQ/咪咕虽然同一个 key 也能打，
/// 但那些平台的搜索协议各一套（酷我 musicu、QQ 要 g_tk 签名），接进来是另一件
/// 工程的量；听书侧的酷我链路本来就在，不必混用。
/// ─────────────────────────────────────────────────────────────────────────────

/// 换链服务（GT Music 内置音源脚本 ikun-music-source.js 的接口）。
///
/// 明文来自 /d/kaifa/音乐/tools/sources/ikun-music-source.js；key 是脚本自带的
/// 公开 key，它随那个 App 发到每台设备上。换链失败只影响「听歌」，听书五源一条
/// 都不依赖它。
const String kIkunApiBase = 'https://c.wwwweb.top';
const String kIkunApiKey = 'IKM-P71400001-T69ereBxJ3D9Z3O5-m2';

/// 网易云搜索/详情接口的 host（旧 web 接口，无需登录态）。
const String kNeteaseHost = 'http://music.163.com';

/// 音源 id。持久化权重用它，改名等于把历史统计清零。
const String kNeteaseSourceId = 'wy.ikun';

/// 一首歌在调度器里的标识。wy: 前缀让 [SourceSpec.accepts] 一眼认出，不会和
/// 听书的纯数字 rid / bookId:movieId / q:cid:pid / bili:BV:cid 打架。
String neteaseRid(int id) => 'wy:$id';

/// 反解 [neteaseRid]。不是网易云标识就返回 null。
int? neteaseIdOf(String rid) {
  if (!rid.startsWith('wy:')) return null;
  return int.tryParse(rid.substring(3).trim());
}

/// ikun 回包里的 `quality` 字段 → 我们认识的档位。
///
/// 这一格是「如实回报」的全部实现。ikun 的上游会**自己降级**：请求 `flac` 而
/// 这首歌只有 320k 的母带，回包里 `quality` 就是 `320k`；`master` 也可能只落
/// 回 flac（实测「雨声」这种畅听曲三档一律回 320k）。拿请求档当结果档就是谎报，
/// 用户会在胶囊上看到「母带」而耳朵听到 320k。
///
/// `hires` 映射到 flac 是实测结论：ikun 没有 Hi-Res 这一档，传 `hires` 回包
/// 就是 `quality: "flac"`、字节数与 flac 一模一样。
const Map<String, MusicQuality> _kServedQuality = <String, MusicQuality>{
  'master': MusicQuality.master,
  'atmos': MusicQuality.atmos,
  'flac': MusicQuality.flac,
  'hires': MusicQuality.flac,
  '320k': MusicQuality.k320,
  'exhigh': MusicQuality.k320,
  '128k': MusicQuality.k128,
  'standard': MusicQuality.k128,
};

/// 搜索到的一首歌。
class NeteaseSong {
  const NeteaseSong({
    required this.id,
    required this.name,
    required this.artist,
    required this.album,
    required this.durationMs,
    this.fee = 0,
    this.popularity,
    this.originCoverType,
    this.versionNote = '',
  });

  /// 网易云歌曲 id（换直链就用它）。
  final int id;
  final String name;
  final String artist;
  final String album;
  final int durationMs;

  /// 源站的付费标记：0 免费、1 VIP、8 低音质免费。只做提示不做拦截 —— 能不能
  /// 取到链路由换链接口说了算，我们替用户提前拒绝等于自己制造假空。
  final int fee;

  /// 0..100 归一化热度（源站 `pop`）。
  final int? popularity;

  /// 源站 `originCoverType`：1=原唱，2=翻唱，其余/缺失=未知。
  final int? originCoverType;

  /// 别名 / 译名拼出的版本提示（`alia` + `tns`）。
  final String versionNote;

  /// 时长（秒），取不到为 0。
  int get seconds => durationMs <= 0 ? 0 : (durationMs / 1000).round();

  /// 「歌手 · 专辑」那一行。
  String get subtitle =>
      [artist, album].where((s) => s.trim().isNotEmpty).join(' · ');
}

/// 搜索结果里的一条歌单。
///
/// 搜索接口(`type=1000`)与单曲(`type=1`)是同一个口子的两个入口，返回体形状
/// 完全不同：歌单那支只留界面用得到的字段，description / playlistType /
/// creator 头像这些一律不搬 —— 一份 4KB 的原始 JSON 不该长进模型里。
class NeteasePlaylistRow {
  const NeteasePlaylistRow({
    required this.id,
    required this.name,
    this.cover = '',
    this.trackCount = 0,
    this.playCount = 0,
    this.creator = '',
  });

  final int id;
  final String name;
  final String cover;
  final int trackCount;
  final int playCount;

  /// 创建者昵称（歌单详情页那句说明用得上）。
  final String creator;
}

/// 网易云客户端：搜歌 + 取封面 + 换直链。
///
/// 只持有一个 [HttpClient]，用完 dispose。所有请求都带超时：接口挂住的时候
/// 界面该显示「没搜到」，而不是转圈转到用户杀进程。
class NeteaseClient {
  NeteaseClient({
    HttpClient? client,
    String searchBase = kNeteaseHost,
    String apiBase = kIkunApiBase,
  }) : _client = client ?? HttpClient(),
       _ownsClient = client == null,
       _searchBase = searchBase.endsWith('/')
           ? searchBase.substring(0, searchBase.length - 1)
           : searchBase,
       _apiBase = apiBase.endsWith('/')
           ? apiBase.substring(0, apiBase.length - 1)
           : apiBase;

  final HttpClient _client;

  /// 只关自己建的 client。注入进来的实例归调用方管：测试里的假 client 往
  /// 往只实现少数成员，替别人 close 会在 dispose 阶段抛 NoSuchMethodError。
  final bool _ownsClient;
  final String _searchBase;
  final String _apiBase;

  static const Duration _timeout = Duration(seconds: 8);

  /// 内置网易云换链（ikun c.wwwweb.top 的 music/url）真实支持的档位：
  /// 只有 128k / 320k / 无损 / 全景声 / 母带，没有 Hi-Res、也没有 24Bit。
  /// 与 [MusicQuality.capabilities]（含 LX 脚本口径，七档全）分开：这条内置口
  /// 若照平台能力表退档，会向它白问 hires / flac24bit 两档再失败。
  static const List<MusicQuality> _chainTiers = <MusicQuality>[
    MusicQuality.k128,
    MusicQuality.k320,
    MusicQuality.flac,
    MusicQuality.atmos,
    MusicQuality.master,
  ];

  static const _cookie = 'appver=2.0.2; os=pc';

  static const _ua =
      'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  /// 所有请求都自带 .timeout(_timeout)，覆盖连接、收响应、读 body 三段，
  /// 所以不设 client 级 connectionTimeout。
  void dispose() {
    if (!_ownsClient) return;
    try {
      _client.close(force: true);
    } catch (_) {
      // 收尾动作，失败没有补偿手段；HttpClient() 可能被 HttpOverrides 换成
      // 只实现少数成员的替身（测试、隧道代理），它没有 close 也不该拖垮 dispose。
    }
  }

  /// 搜歌。空关键词返回空表（不发请求）。
  Future<List<NeteaseSong>> search(
    String keyword, {
    int limit = 30,
    int offset = 0,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final uri = Uri.parse(
      '$_searchBase/api/search/get/web?s=${Uri.encodeQueryComponent(kw)}'
      '&type=1&offset=$offset&limit=$limit',
    );
    final map = await _getJson(uri);
    final result = map['result'];
    if (result is! Map) return const [];
    final songs = result['songs'];
    if (songs is! List) return const [];
    final out = <NeteaseSong>[];
    for (final row in songs.whereType<Map>()) {
      final song = parseSong(row.cast<String, dynamic>());
      if (song != null) out.add(song);
    }
    return out;
  }

  /// 搜歌单。空关键词返回空表（不发请求）。
  ///
  /// 与 [search] 共用旧版 web 口子：`/api/search/get/web` 按 `type` 分流，
  /// 歌单落在 `result.playlists[]`（实测 2026-11-02：id / name /
  /// coverImgUrl / trackCount / playCount / creator.nickname 都在）。
  Future<List<NeteasePlaylistRow>> searchPlaylists(
    String keyword, {
    int limit = 20,
    int offset = 0,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final uri = Uri.parse(
      '$_searchBase/api/search/get/web?s=${Uri.encodeQueryComponent(kw)}'
      '&type=1000&offset=$offset&limit=$limit',
    );
    final map = await _getJson(uri);
    final result = map['result'];
    if (result is! Map) return const [];
    final rows = result['playlists'];
    if (rows is! List) return const [];
    final out = <NeteasePlaylistRow>[];
    for (final row in rows.whereType<Map>()) {
      final pl = parsePlaylist(row.cast<String, dynamic>());
      if (pl != null) out.add(pl);
    }
    return out;
  }

  /// 单条歌单搜索结果 → [NeteasePlaylistRow]。
  static NeteasePlaylistRow? parsePlaylist(Map<String, dynamic> row) {
    final id = int.tryParse('${row['id'] ?? ''}');
    if (id == null || id <= 0) return null;
    final name = '${row['name'] ?? ''}'.trim();
    if (name.isEmpty) return null;
    final creator = row['creator'];
    return NeteasePlaylistRow(
      id: id,
      name: name,
      // 源站给的封面一律是 http，Android 9+ 默认禁明文，直接换成 https：
      // 网易云的图床两条都通，换完不会多一次重定向。
      cover: '${row['coverImgUrl'] ?? ''}'.trim().replaceFirst(
        'http://',
        'https://',
      ),
      trackCount: (row['trackCount'] as num?)?.toInt() ?? 0,
      playCount: (row['playCount'] as num?)?.toInt() ?? 0,
      creator: creator is Map ? '${creator['nickname'] ?? ''}'.trim() : '',
    );
  }

  /// 单条搜索结果 → [NeteaseSong]。字段缺失或 id 不成立返回 null。
  ///
  /// 抽成静态方法是为了单测能在不联网的情况下锁住解析口径：这两个接口是十年前
  /// 的旧版，字段名（artists / album.name / duration）一动就全乱。
  static NeteaseSong? parseSong(Map<String, dynamic> row) {
    final id = int.tryParse('${row['id'] ?? ''}');
    if (id == null || id <= 0) return null;
    final name = '${row['name'] ?? ''}'.trim();
    if (name.isEmpty) return null;
    final artists = row['artists'];
    final names = <String>[];
    if (artists is List) {
      for (final a in artists.whereType<Map>()) {
        final n = '${a['name'] ?? ''}'.trim();
        if (n.isNotEmpty) names.add(n);
      }
    }
    final album = row['album'];
    final albumName = album is Map ? '${album['name'] ?? ''}'.trim() : '';
    // pop 是 0..100 的分数；个别响应可能给小数或越界值，统一夹到区间内。
    final rawPop = row['pop'];
    final int? pop;
    if (rawPop is num) {
      pop = rawPop.round().clamp(0, 100);
    } else if (rawPop is String) {
      final parsed = num.tryParse(rawPop.trim());
      pop = parsed?.round().clamp(0, 100);
    } else {
      pop = null;
    }
    final rawOrigin = row['originCoverType'];
    final int? origin;
    if (rawOrigin is num) {
      origin = rawOrigin.round();
    } else if (rawOrigin is String) {
      origin = int.tryParse(rawOrigin.trim());
    } else {
      origin = null;
    }
    final notes = <String>[];
    for (final key in const <String>['alia', 'tns']) {
      final raw = row[key];
      if (raw is List) {
        for (final v in raw) {
          final text = '$v'.trim();
          if (text.isNotEmpty && text != 'null') notes.add(text);
        }
      } else if (raw is String && raw.trim().isNotEmpty) {
        notes.add(raw.trim());
      }
    }
    return NeteaseSong(
      id: id,
      name: name,
      artist: prettyArtist(names.join('&')),
      album: albumName,
      durationMs: (row['duration'] as num?)?.toInt() ?? 0,
      fee: (row['fee'] as num?)?.toInt() ?? 0,
      popularity: pop,
      originCoverType: origin,
      versionNote: notes.join(' / '),
    );
  }

  /// 批量取封面：id → 图片地址。
  ///
  /// 搜索响应只有 album.picId（一个哈希），拼不出域名，所以必须走详情接口。
  /// 一次最多 20 个 id。取不到就不返回该 id —— 界面拿不到封面会走占位图，比给
  /// 一条 404 的空地址诚实。
  ///
  /// `appver=2.0.2&os=pc` 不是可选参数：缺了它详情接口对任何 id 都回
  /// `{"songs":[]}`（HTTP 仍是 200），加了才会返回 album.picUrl。
  Future<Map<int, String>> covers(List<int> ids) async {
    if (ids.isEmpty) return const {};
    final batch = ids.take(100).toList(growable: false);
    final uri = Uri.parse(
      '$_searchBase/api/song/detail/?ids='
      '${Uri.encodeQueryComponent('[${batch.join(',')}]')}'
      '&appver=2.0.2&os=pc',
    );
    final map = await _getJson(uri);
    final songs = map['songs'];
    if (songs is! List) return const {};
    final out = <int, String>{};
    for (final row in songs.whereType<Map>()) {
      final id = int.tryParse('${row['id'] ?? ''}');
      final album = row['album'];
      if (id == null || album is! Map) continue;
      final pic = '${album['picUrl'] ?? ''}'.trim();
      if (pic.startsWith('http')) out[id] = pic;
    }
    return out;
  }

  /// 批量取音质档：id → '无损' / '320K' / '128K'（取不到就不返回该 id）。
  ///
  /// 搜索接口（/api/search/get/web）不回报码率，所以搜索页的网易云行原本没有
  /// 音质小牌（只有 QQ / 酷狗 / 酷我那几家带字段）。这里补一次批量详情：
  /// /api/v3/song/detail?c=[{id:…}] 一次能带 100 个 id，逐首给 h/m/l/sq/hr
  /// 五个码率对象，正好够填一屏。别用老接口 /api/song/detail：那条现在
  /// 把 hMusic… 全返回 null（2026-11-08 实测 5 个主流 id 都为 None）。
  ///
  /// 档位口径与搜索页那颗 _qualityTag 对齐：sq（FLAC）/ hr（Hi-Res）都算
  /// 「无损」——搜索行只有「无损 / 320K / 128K」三档的表现空间。
  Future<Map<int, String>> qualities(List<int> ids) async {
    if (ids.isEmpty) return const {};
    final batch = ids.take(100).toList(growable: false);
    final c = Uri.encodeQueryComponent(
      jsonEncode(<Map<String, int>>[
        for (final id in batch) <String, int>{'id': id},
      ]),
    );
    final uri = Uri.parse('$_searchBase/api/v3/song/detail?c=$c');
    final map = await _getJson(uri);
    final songs = map['songs'];
    if (songs is! List) return const {};
    final out = <int, String>{};
    for (final row in songs.whereType<Map>()) {
      final id = int.tryParse('${row['id'] ?? ''}');
      if (id == null) continue;
      final q = _qualityOfDetail(row);
      if (q.isNotEmpty) out[id] = q;
    }
    return out;
  }

  /// 从 v3 详情的一条 songs[] 读档位。sq=FLAC、hr=Hi-Res 都归「无损」。
  static String _qualityOfDetail(Map row) {
    bool has(Object? node) =>
        node is Map && ((node['br'] as num?)?.toInt() ?? 0) > 0;
    if (has(row['hr']) || has(row['sq'])) return '无损';
    if (has(row['h'])) return '320K';
    if (has(row['m']) || has(row['l'])) return '128K';
    return '';
  }

  /// 取歌词。没有歌词的曲子回 [Lrc.empty]，不是异常 —— 「这首没词」和「网断了」
  /// 是两件事，界面要分得开。
  ///
  /// 与换链解耦：歌词走网易云自己的 web 接口，不经过 ikun 换链服务，也不消耗
  /// 那个 key 的额度。`lv/kv/tv = -1` 是「有多少给多少」：lv 整行、kv 逐字、
  /// tv 译文，实测回来 `lrc` + `tlyric`，`klyric` 通常为空。
  Future<Lrc> lyric(int id) async {
    // v1 比老接口给得全：同一首实测 lrc 2471 vs 2386 字节、yrc 6693 vs 6630；
    // cp=false 是「不要精简版」。yv/ytv 才讨得到逐字 yrc —— 老接口也认这些参数，
    // 但内容更少。
    final uri = Uri.parse(
      '$_searchBase/api/song/lyric/v1?os=pc&id=$id'
      '&lv=-1&kv=-1&tv=-1&rv=-1&yv=-1&ytv=-1&yrv=-1&cp=false',
    );
    final map = await _getJson(uri);
    String body(Object? node) =>
        node is Map ? '${node['lyric'] ?? ''}'.trim() : '';

    // 有 yrc 就走逐字。实测流行曲命中约一半（32 首里 16 首有），没有的退整行，
    // 所以两条路都得留 —— 不能为了「想要逐字」把整行 LRC 丢掉。
    final yrc = body(map['yrc']);
    if (yrc.isNotEmpty) {
      final yt = body(map['ytlrc']);
      // 逐字罗马音优先取 yromalrc，空则退回行级 romalrc（接口两个字段都给）。
      final yr = body(map['yromalrc']);
      final yroma = yr.isEmpty ? body(map['romalrc']) : yr;
      final worded = LyricParser.normalize(
        LyricParser.parseYrc(
          yrc,
          translation: yt.isEmpty ? null : yt,
          romaji: yroma.isEmpty ? null : yroma,
        ),
      );
      if (worded.isNotEmpty) return worded;
    }
    return LyricParser.normalize(
      LyricParser.parse(
        body(map['lrc']),
        translation: body(map['tlyric']),
        romaji: body(map['romalrc']),
      ),
    );
  }

  /// 换直链。按 [quality] 起手，取不到就沿 [MusicQuality.ladderFor] 往下退。
  ///
  /// 风控（403/429）不降级：换一档音质解决不了「这一轮请求不像真人」，继续打
  /// 只会加重风控。其余失败（500 取链失败最常见）才往下退一档。
  Future<String> resolveUrl(int id, {String quality = 'flac'}) async {
    final start = MusicQuality.tryOf(quality) ?? MusicQuality.flac;
    return (await resolveUrlLink(id, quality: start)).url;
  }

  /// [resolveUrl] 的带档位版本：从 [quality] 起手、沿它自己的 ladder 往下退，
  /// 并把真正成功的那一档一起交回来。
  ///
  /// 只往下退不往上试（见 [MusicQuality.ladderFor]）：用户选 320k 就是不想付
  /// 无损那份流量，链路不该背着他升级。档位表按平台取 —— 网易云没有 Hi-Res，
  /// 不能让它替用户去试一档拿不到的。
  Future<SourceLink> resolveUrlLink(
    int id, {
    MusicQuality quality = MusicQuality.flac,
    bool exact = false,
  }) async {
    Object? last;
    for (final level in MusicQuality.ladderFor(
      MusicPlatform.netease,
      quality,
      exact: exact,
      capability: _chainTiers,
    )) {
      try {
        final got = await _resolveOne(id, level.id);
        // 报服务端真正给的档，不是我们求的档（理由见 _kServedQuality）。
        return SourceLink(
          got.url,
          quality: _kServedQuality[got.served] ?? level,
        );
      } on SourceException catch (e) {
        last = e;
        if (e.kind == SourceErrorKind.riskControl) rethrow;
      } catch (e) {
        last = e;
      }
    }
    throw last is SourceException
        ? last
        : SourceException('网易云取链失败：$last', kind: SourceErrorKind.parse);
  }

  /// 打一次换链，交回直链与**服务端自报的档位**（`quality` 字段，可能为空）。
  Future<({String url, String served})> _resolveOne(
    int id,
    String quality,
  ) async {
    final uri = Uri.parse('$_apiBase/music/url');
    final map = await _postJson(uri, {
      'source': 'wy',
      'musicId': '$id',
      'quality': quality,
    });
    final code = (map['code'] as num?)?.toInt() ?? 0;
    final url = '${map['url'] ?? ''}'.trim();
    if (code == 200 && url.startsWith('http')) {
      return (url: url, served: '${map['quality'] ?? ''}'.trim());
    }
    // 403 鉴权失败 / 429 过速 → 这一轮别再来；其余（500 取链失败、版权下架、
    // 字段变样）都算「这一首这一档不行」。
    final kind = switch (code) {
      403 || 429 => SourceErrorKind.riskControl,
      404 => SourceErrorKind.copyright,
      _ => SourceErrorKind.parse,
    };
    throw SourceException(
      'ikun 换链失败（$quality · code $code${map['message'] == null ? '' : ' · ${map['message']}'}）',
      kind: kind,
      retryAfter: code == 429 ? const Duration(seconds: 30) : null,
    );
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final req = await _client.getUrl(uri).timeout(_timeout);
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    req.headers.set(HttpHeaders.refererHeader, '$_searchBase/');
    // 网易云旧版 web 接口按 Cookie 里的客户端标识分流：带 pc 标识才会返回
    // 完整字段（详情接口连 album.picUrl 都只在带标识时给）。
    req.headers.set(HttpHeaders.cookieHeader, _cookie);
    final resp = await req.close().timeout(_timeout);
    final body = await resp
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(_timeout);
    if (resp.statusCode != HttpStatus.ok) {
      throw SourceException(
        '网易云 HTTP ${resp.statusCode}',
        kind: resp.statusCode == 429 || resp.statusCode == 403
            ? SourceErrorKind.riskControl
            : SourceErrorKind.parse,
      );
    }
    return _decode(body);
  }

  Future<Map<String, dynamic>> _postJson(Uri uri, Object body) async {
    final req = await _client.postUrl(uri).timeout(_timeout);
    req.headers.contentType = ContentType.json;
    req.headers.set('X-Api-Key', kIkunApiKey);
    // 脚本侧按这个头认宿主版本；写死一个近期版本号即可，不影响鉴权。
    req.headers.set(HttpHeaders.userAgentHeader, 'lx-music-mobile/1.9.1');
    req.write(jsonEncode(body));
    final resp = await req.close().timeout(_timeout);
    final text = await resp
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(_timeout);
    if (resp.statusCode != HttpStatus.ok) {
      throw SourceException(
        'ikun HTTP ${resp.statusCode}',
        kind: resp.statusCode == 429 || resp.statusCode == 403
            ? SourceErrorKind.riskControl
            : SourceErrorKind.parse,
        retryAfter: resp.statusCode == 429 ? const Duration(seconds: 30) : null,
      );
    }
    return _decode(text);
  }

  /// 源站偶尔回来带 BOM 或前后空白的 JSON，硬 parse 会抛 FormatException。
  /// 统一换成 [SourceException]：上层记账时要能分清「源的错」还是「网络的错」。
  static Map<String, dynamic> _decode(String body) {
    final t = body.trim();
    if (t.isEmpty) {
      throw const SourceException('网易云返回空响应');
    }
    try {
      final v = jsonDecode(t);
      if (v is Map<String, dynamic>) return v;
      if (v is Map) return v.cast<String, dynamic>();
    } on FormatException catch (e) {
      throw SourceException('网易云返回不是 JSON：${e.message}');
    }
    throw const SourceException('网易云返回结构不认识');
  }
}

/// 一首歌 → 单集 [BookAudio]。
///
/// 纯本地拼装，不打网络：这样「播放历史」里点一首老歌能立刻回到播放页，不必先
/// 搜一遍确认它还在不在。直链是播放那一刻才去换的。
BookAudio neteaseBook(RemoteBook book) {
  final id = int.tryParse(book.id) ?? 0;
  return BookAudio(
    id: book.localId,
    albumId: id,
    title: book.title,
    artist: book.artist,
    total: 1,
    cover: book.cover,
    palette: null,
    episodes: [
      Episode(
        index: 1,
        rid: neteaseRid(id),
        name: book.title,
        duration: book.trackSeconds,
      ),
    ],
  );
}

/// 搜歌 → 可直接喂给现有列表的 [RemoteBook]。
///
/// 用 [RemoteBook] 而不是自己一套行模型，是为了让搜索页那列「在线书目」原样收
/// 下歌曲：封面、标题、副标题、点击开播、加载转圈、失败提示全都不用改。
class NeteaseCatalog {
  NeteaseCatalog(this._client);

  final NeteaseClient _client;

  Future<List<RemoteBook>> search(String keyword, {int limit = 12}) async {
    final songs = await _client.search(keyword, limit: limit);
    if (songs.isEmpty) return const [];
    // 封面失败不影响出歌：没有封面就用占位图，别为了一张图把整批结果丢掉。
    var covers = const <int, String>{};
    try {
      covers = await _client.covers([for (final s in songs) s.id]);
    } catch (_) {
      covers = const {};
    }
    return [
      for (final s in songs)
        RemoteBook(
          id: '${s.id}',
          title: s.name,
          artist: s.artist,
          author: s.album,
          cover: covers[s.id] ?? '',
          desc: s.subtitle,
          categoryId: '',
          sourceId: RemoteBook.netease,
          episodeCount: 1,
          heat: 0,
          // trackTitle 留空：歌曲的「专辑名」就是它自己，填进来界面会把标题
          // 显示两遍。时长交给 trackSeconds，副标题写「单集 3:41」。
          trackSeconds: s.seconds,
        ),
    ];
  }

  Future<BookAudio> loadBook(RemoteBook book) async => neteaseBook(book);

  void dispose() => _client.dispose();
}

/// 网易云单曲这条播放链路。
///
/// 经 [SourceRouter.extraSpecs] 注入，排在写死链路之后、规则源之前（见
/// lib/source.dart 的装配顺序）。accepts 只认 wy: 前缀 —— 这点很要紧：听书的
/// rid 都是纯数字或其它前缀，一旦让它接手，会把每次听书的失败记到音乐链路的
/// 权重上。
SourceSpec neteaseSourceSpec({NeteaseClient? client}) {
  final shared = client ?? NeteaseClient();
  return SourceSpec(
    id: kNeteaseSourceId,
    platform: '网易云',
    name: '歌曲换链',
    desc: 'music.163.com 搜索 · c.wwwweb.top 取直链（flac→320k→128k）',
    // 种子给中间值：它只处理 wy: 前缀，和听书链路不抢活，权重高低影响不到
    // 听书；给太高会让「没测过」的它排到实测过的回声前面。
    seed: 120,
    accepts: (rid) => rid.startsWith('wy:'),
    // 网易云直链带时间戳签名，同一条地址放一两个小时仍可拉；保守按 30 分钟
    // 算，过期就重换（一次 POST 的事）。
    lifetime: const Duration(minutes: 30),
    fetch: (rid) async {
      final id = neteaseIdOf(rid);
      if (id == null) {
        throw SourceException(
          '网易云 rid 不成立：$rid',
          kind: SourceErrorKind.invalidUrl,
        );
      }
      return shared.resolveUrl(id);
    },
    // 有档位时走带档位的入口：ladder 在客户端内部退，退到哪一档也由它报。
    fetchQuality: (rid, quality) async {
      final id = neteaseIdOf(rid);
      if (id == null) {
        throw SourceException(
          '网易云 rid 不成立：$rid',
          kind: SourceErrorKind.invalidUrl,
        );
      }
      return shared.resolveUrlLink(id, quality: quality);
    },
    // 只要这一档（跨平台换源用，见 SourceSpec.fetchExact）。
    fetchExact: (rid, quality) async {
      final id = neteaseIdOf(rid);
      if (id == null) {
        throw SourceException(
          '网易云 rid 不成立：$rid',
          kind: SourceErrorKind.invalidUrl,
        );
      }
      return shared.resolveUrlLink(id, quality: quality, exact: true);
    },
  );
}

/// 歌词缓存：整次会话里同一首歌的歌词不会变。
///
/// 点封面进歌词页、退出、再进是高频动作，每次都打一遍接口既慢又白烧源站的
/// 额度。上限 128 首：一部手机一晚上听不到这么多首，真超了按插入顺序丢最旧的。
final Map<int, Lrc> _lyricCache = <int, Lrc>{};
const int _lyricCacheLimit = 128;
NeteaseClient? _lyricClient;

/// 按歌曲 id 取歌词（带缓存）。界面层只认这一个入口。
///
/// 失败直接抛 [SourceException]：调用方要能区分「这首没词」（拿到
/// [Lrc.empty]）和「这次没连上」（抛出）—— 前者说「暂无歌词」，后者该提示
/// 重试，两者混成一句就是在骗用户。
Future<Lrc> neteaseLyric(int id, {NeteaseClient? client}) async {
  final hit = _lyricCache[id];
  if (hit != null) return hit;
  final lrc = await (client ?? (_lyricClient ??= NeteaseClient())).lyric(id);
  if (_lyricCache.length >= _lyricCacheLimit) {
    _lyricCache.remove(_lyricCache.keys.first);
  }
  _lyricCache[id] = lrc;
  return lrc;
}

/// 测试用：清空缓存，避免用例之间互相污染。
void clearLyricCache() => _lyricCache.clear();
