/// 「当前账号的推荐」—— 首页那一排卡片的数据源。
///
/// 两个平台各一条接口，全部**实探过**（2026-10-28，本机直连）：
///
///   网易云  GET https://music.163.com/api/personalized/playlist
///              ?limit=6&offset=0&total=true
///              匿名 → 游客热门歌单；带 MUSIC_U → 推荐给当前账号。
///              同一个地址，cookie 有无决定语义 —— 这是「登录后才是个性化」
///              的最省事实现，不需要碰 weapi。
///
///   酷狗    GET http://mobilecdn.kugou.com/api/v3/rank/list
///              ?apiver=3&plat=0&channel=0&page=1&pagesize=6
///              匿名可打，回榜单（rankname/rankid/imgurl）。
///
///   酷狗    POST everydayrec.service.kugou.com/everyday_song_recommend
///              body {platform: android, userid}，要登录态。
///              2026-11-06 拿真 token 实探：回 111KB、data.song_list 30 首，
///              是「针对这个账号」的每日推荐；而 user/recommand 与
///              recommend/special 即使带上 token 依旧 Access Deny。
///              所以登录后走这一路，没登录才退回榜单。
///
/// 两家的返回结构完全不同，所以解析各自一个纯函数（parseXxx），可在测试里
/// 用固定 JSON 钉住；网络只走注入的 RecommendGetter，单测不联网。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kugou_api/kugou_api.dart' as kg;

import 'account_platform.dart';
import 'account_store.dart';

/// 首页一张推荐卡片。
class RecommendCard {
  const RecommendCard({
    required this.platform,
    required this.id,
    required this.title,
    this.subtitle = '',
    this.cover,
    this.plays,
  });

  final AccountPlatform platform;

  /// 平台内的 id（网易云歌单 id / 酷狗榜单 id）。
  final String id;

  final String title;
  final String subtitle;

  /// 封面地址，可能为 null（酷狗部分榜单没有图）。
  final String? cover;

  /// 播放量/订阅数，有就显示，没有就不显示 —— 不做「0 次播放」这种假数据。
  final int? plays;

  Map<String, Object?> toJson() => <String, Object?>{
    'platform': platform.id,
    'id': id,
    'title': title,
    'subtitle': subtitle,
    'cover': cover,
    'plays': plays,
  };
}

/// 一个平台的一组推荐。
class RecommendFeed {
  const RecommendFeed({
    required this.platform,
    required this.cards,
    this.title = '',
    this.error,
    this.personalized = false,
  });

  final AccountPlatform platform;
  final List<RecommendCard> cards;

  /// 区块标题。登录态不同标题不同（「推荐给你」/「热门」）。
  final String title;

  /// 拉取失败的原因；cards 为空时才看它。
  final String? error;

  /// 这份数据是不是「针对这个账号」的。
  final bool personalized;

  bool get ok => error == null && cards.isNotEmpty;

  static RecommendFeed failed(AccountPlatform p, String why) =>
      RecommendFeed(platform: p, cards: const <RecommendCard>[], error: why);
}

/// 注入的 HTTP 出口：给 uri 与头，回正文。单测里换成固定 JSON。
typedef RecommendGetter = Future<String> Function(
  Uri uri,
  Map<String, String> headers,
);

/// 默认出口（真发请求）。
Future<String> httpGetText(
  Uri uri,
  Map<String, String> headers, {
  Duration timeout = const Duration(seconds: 10),
  HttpClient? client,
}) async {
  final c = client ?? HttpClient();
  final owned = client == null;
  try {
    final req = await c.getUrl(uri).timeout(timeout);
    headers.forEach(req.headers.set);
    final resp = await req.close().timeout(timeout);
    if (resp.statusCode != 200) {
      throw HttpException('HTTP ${resp.statusCode}', uri: uri);
    }
    return await resp.transform(utf8.decoder).join().timeout(timeout);
  } finally {
    if (owned) c.close(force: true);
  }
}

// ── 网易云 ────────────────────────────────────────────────────────────────

const String kNeteasePersonalizedUrl =
    'https://music.163.com/api/personalized/playlist';

/// 网易云的「推荐歌单」。cookie 为空时是游客热门，带了就是个性的。
RecommendFeed parseNeteaseRecommend(String body, {bool personalized = false}) {
  final Object? raw;
  try {
    raw = jsonDecode(body);
  } catch (_) {
    return RecommendFeed.failed(AccountPlatform.netease, '返回不是 JSON');
  }
  if (raw is! Map) {
    return RecommendFeed.failed(AccountPlatform.netease, '返回不是对象');
  }
  final code = raw['code'];
  if (code is int && code != 200) {
    return RecommendFeed.failed(AccountPlatform.netease, '接口报 code=$code');
  }
  final list = raw['result'];
  if (list is! List) {
    return RecommendFeed.failed(AccountPlatform.netease, '没有 result 字段');
  }

  final cards = <RecommendCard>[];
  for (final e in list) {
    if (e is! Map) continue;
    final id = e['id'];
    final name = e['name'];
    if (id == null || name is! String || name.trim().isEmpty) continue;
    final creator = e['creator'];
    final maker = creator is Map && creator['nickname'] is String
        ? creator['nickname'] as String
        : '';
    final tracks = e['trackCount'];
    final parts = <String>[
      if (maker.isNotEmpty) maker,
      if (tracks is int && tracks > 0) '$tracks 首',
    ];
    cards.add(
      RecommendCard(
        platform: AccountPlatform.netease,
        id: '$id',
        title: name.trim(),
        subtitle: parts.join(' · '),
        cover: e['picUrl'] is String && (e['picUrl'] as String).isNotEmpty
            ? e['picUrl'] as String
            : null,
        plays: e['playCount'] is int ? e['playCount'] as int : null,
      ),
    );
  }
  if (cards.isEmpty) {
    return RecommendFeed.failed(AccountPlatform.netease, '没有歌单');
  }
  return RecommendFeed(
    platform: AccountPlatform.netease,
    cards: cards,
    title: personalized ? '推荐给你' : '大家都在听',
    personalized: personalized,
  );
}

Future<RecommendFeed> fetchNeteaseRecommend({
  String? cookie,
  RecommendGetter get = httpGetText,
  int limit = 6,
}) async {
  final uri = Uri.parse(
    '$kNeteasePersonalizedUrl?limit=$limit&offset=0&total=true',
  );
  final headers = <String, String>{
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile',
    'Referer': 'https://music.163.com/',
    'Cookie': ?cookie,
  };
  try {
    final body = await get(uri, headers);
    return parseNeteaseRecommend(body, personalized: cookie != null);
  } catch (e) {
    return RecommendFeed.failed(AccountPlatform.netease, '$e');
  }
}

// ── 酷狗 ──────────────────────────────────────────────────────────────────

const String kKugouRankListUrl = 'http://mobilecdn.kugou.com/api/v3/rank/list';

RecommendFeed parseKugouRecommend(String body) {
  final Object? raw;
  try {
    raw = jsonDecode(body);
  } catch (_) {
    return RecommendFeed.failed(AccountPlatform.kugou, '返回不是 JSON');
  }
  if (raw is! Map) return RecommendFeed.failed(AccountPlatform.kugou, '返回不是对象');
  final data = raw['data'];
  if (data is! Map) {
    return RecommendFeed.failed(AccountPlatform.kugou, '没有 data 字段');
  }
  final list = data['info'];
  if (list is! List) {
    return RecommendFeed.failed(AccountPlatform.kugou, '没有 info 字段');
  }

  final cards = <RecommendCard>[];
  for (final e in list) {
    if (e is! Map) continue;
    final id = e['rankid'];
    final name = e['rankname'];
    if (id == null || name is! String || name.trim().isEmpty) continue;
    final intro = e['intro'];
    cards.add(
      RecommendCard(
        platform: AccountPlatform.kugou,
        id: '$id',
        title: name.trim(),
        subtitle: intro is String ? intro.trim() : '',
        cover: e['imgurl'] is String && (e['imgurl'] as String).isNotEmpty
            ? e['imgurl'] as String
            : null,
        plays: e['play_times'] is int ? e['play_times'] as int : null,
      ),
    );
  }
  if (cards.isEmpty) return RecommendFeed.failed(AccountPlatform.kugou, '榜单为空');
  return RecommendFeed(
    platform: AccountPlatform.kugou,
    cards: cards,
    title: '排行榜',
  );
}

Future<RecommendFeed> fetchKugouRecommend({
  String? cookie,
  RecommendGetter get = httpGetText,
  int limit = 6,
}) async {
  final uri = Uri.parse(
    '$kKugouRankListUrl?apiver=3&plat=0&channel=0&page=1&pagesize=$limit',
  );
  final headers = <String, String>{
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile',
    'Cookie': ?cookie,
  };
  try {
    return parseKugouRecommend(await get(uri, headers));
  } catch (e) {
    return RecommendFeed.failed(AccountPlatform.kugou, '$e');
  }
}

// ── 酷狗每日推荐（要登录） ────────────────────────────────────────────────

const String kKugouDailyRouter = 'everydayrec.service.kugou.com';
const String kKugouDailyPath = '/everyday_song_recommend';

/// 把 `token=…; userid=…` 拆成两段；缺任何一段都算没登录。
({String token, int userid})? parseKugouCookie(String? cookie) {
  if (cookie == null || cookie.trim().isEmpty) return null;
  String? token;
  int? userid;
  for (final part in cookie.split(';')) {
    final i = part.indexOf('=');
    if (i <= 0) continue;
    final k = part.substring(0, i).trim();
    final v = part.substring(i + 1).trim();
    if (k == 'token' && v.isNotEmpty) token = v;
    if (k == 'userid') userid = int.tryParse(v);
  }
  if (token == null || userid == null) return null;
  return (token: token, userid: userid);
}

/// 每日推荐的出口。默认走 kugou_api（签名/加密由它负责），单测换成固定 JSON。
typedef KugouDailyFetcher = Future<String> Function(String token, int userid);

Future<String> fetchKugouDailyJson(String token, int userid) async {
  final api = kg.KuGouApi(token: token, userid: userid);
  try {
    final raw = await api.client.post<Map<String, dynamic>>(
      kKugouDailyPath,
      body: <String, dynamic>{'platform': 'android', 'userid': userid},
      router: kKugouDailyRouter,
      encryptType: kg.EncryptType.android,
    );
    return jsonEncode(raw);
  } finally {
    api.dispose();
  }
}

/// 单曲封面：trans_param.union_cover / sizable_cover 都是
/// `http://imge.kugou.com/stdmusic/{size}/<日期>/<id>.jpg`，把 {size} 换 240。
String? _kugouSongCover(Map e) {
  for (final holder in <Object?>[e['trans_param'], e]) {
    final v = holder is Map
        ? (holder['union_cover'] ?? holder['sizable_cover'])
        : null;
    if (v is String && v.isNotEmpty) return v.replaceAll('{size}', '240');
  }
  return null;
}

/// 解析每日推荐。字段是 songname / author_name / album_name / hash，
/// 封面在 trans_param.union_cover —— 与库的 RecommendSongResult（songs/song_count）
/// 不是一套，所以这里自己解 data.song_list。
RecommendFeed parseKugouDaily(String body) {
  final Object? raw;
  try {
    raw = jsonDecode(body);
  } catch (_) {
    return RecommendFeed.failed(AccountPlatform.kugou, '返回不是 JSON');
  }
  if (raw is! Map) return RecommendFeed.failed(AccountPlatform.kugou, '返回不是对象');
  final data = raw['data'];
  if (data is! Map) {
    final msg = raw['error_code'] ?? raw['status'];
    return RecommendFeed.failed(AccountPlatform.kugou, '没有 data 字段（$msg）');
  }
  final list = data['song_list'];
  if (list is! List) {
    return RecommendFeed.failed(AccountPlatform.kugou, '没有 song_list 字段');
  }

  final plainCover = data['cover_img_url'] is String
      ? data['cover_img_url'] as String
      : null;
  final cards = <RecommendCard>[];
  for (final e in list) {
    if (e is! Map) continue;
    final name = e['songname'] ?? e['filename'];
    final hash = e['hash'];
    if (name is! String || name.trim().isEmpty || hash is! String) continue;
    final parts = <String>[
      if (e['author_name'] is String) (e['author_name'] as String).trim(),
      if (e['album_name'] is String) (e['album_name'] as String).trim(),
    ].where((s) => s.isNotEmpty).toList();
    cards.add(
      RecommendCard(
        platform: AccountPlatform.kugou,
        id: hash,
        title: name.trim(),
        subtitle: parts.join(' · '),
        cover: _kugouSongCover(e) ?? plainCover,
      ),
    );
  }
  if (cards.isEmpty) {
    return RecommendFeed.failed(AccountPlatform.kugou, '每日推荐为空');
  }
  final size = data['song_list_size'] is int
      ? data['song_list_size'] as int
      : cards.length;
  return RecommendFeed(
    platform: AccountPlatform.kugou,
    cards: cards,
    title: '每日推荐 $size 首',
    personalized: true,
  );
}

Future<RecommendFeed> fetchKugouDaily({
  String? cookie,
  KugouDailyFetcher fetch = fetchKugouDailyJson,
  int limit = 10,
}) async {
  final auth = parseKugouCookie(cookie);
  if (auth == null) {
    return RecommendFeed.failed(AccountPlatform.kugou, '没有登录态，拉不到每日推荐');
  }
  try {
    final feed = parseKugouDaily(await fetch(auth.token, auth.userid));
    if (feed.cards.length <= limit) return feed;
    return RecommendFeed(
      platform: feed.platform,
      cards: feed.cards.take(limit).toList(),
      title: feed.title,
      personalized: feed.personalized,
    );
  } catch (e) {
    return RecommendFeed.failed(AccountPlatform.kugou, '$e');
  }
}

/// 一次拉齐两个平台。任何一个失败只影响它自己那一块，不拖累另一个。
///
/// 并发而不是串行：两家超时都是 10 秒，串行最坏 20 秒，首屏等不起。
Future<List<RecommendFeed>> fetchAllRecommend({
  required AccountBook accounts,
  RecommendGetter get = httpGetText,
  KugouDailyFetcher kugouDaily = fetchKugouDailyJson,
}) async {
  final kugouCookie = accounts.cookieOf(AccountPlatform.kugou);
  final results = await Future.wait(<Future<RecommendFeed>>[
    fetchNeteaseRecommend(
      cookie: accounts.cookieOf(AccountPlatform.netease),
      get: get,
    ),
    // 登录了就拉「每日推荐」（真个性化），没登录才退回榜单。
    parseKugouCookie(kugouCookie) != null
        ? fetchKugouDaily(cookie: kugouCookie, fetch: kugouDaily)
        : fetchKugouRecommend(cookie: kugouCookie, get: get),
  ]);
  return results.where((f) => f.cards.isNotEmpty || f.error != null).toList();
}
