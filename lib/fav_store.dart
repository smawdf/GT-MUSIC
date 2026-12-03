import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'local_music.dart';
import 'models.dart';
import 'remote_catalog.dart';

/// 一条「收藏」的书目快照。
///
/// 为什么收藏要自带书目本体：`fav.books` 只存 bookId，而书库（[AppState.db]）
/// 是运行时从源站抓的 —— 冷启动后是空的。补库过去只有两条路：本次会话首页
/// 缓存（[HomeFeed.adopt]）与收听历史，而历史只留一天（[AppState.historyTtl]）。
/// 于是「收藏过、隔天再打开、首页又换了推荐位」三者一叠加，收藏页就空了 ——
/// 用户看到的就是「收藏过后的书，更新之后没有了」。
///
/// 这份快照让收藏自己说得清「我是哪一家的哪一本、叫什么、几张封、多少回」，
/// 补集表不必再看首页缓存与历史的脸色。
class FavMeta {
  const FavMeta({
    required this.id,
    required this.sourceId,
    required this.remoteId,
    required this.title,
    required this.artist,
    required this.cover,
    required this.total,
    this.rid = '',
    this.atMillis = 0,
  });

  /// 本地书 id（带源前缀，与 `AppState.favs` 里那条字符串完全一致）。
  final String id;

  /// 源站标识（echo / kuwo / kuwoTs / qtfm / bili / t78 / subsonic / 音乐平台）。
  final String sourceId;

  /// 去掉源前缀的源站 id（回声 bookId / 酷我 albumid / B 站 bvid …）。
  final String remoteId;

  final String title;
  final String artist;
  final String cover;
  final int total;

  /// 第一集的播放标识。歌曲（单集）靠它直接开播，不必按歌名回搜。
  final String rid;

  /// 收藏那一刻的毫秒时间戳 —— 只用于排序，不影响能否恢复。
  final int atMillis;

  /// 本地音乐 / 单曲下载的源站标识。
  ///
  /// 这两类书的 id 本身就是 `local:<...>`（见 [LocalTrack.toBookAudio]），
  /// 没有可切的源前缀 —— 源站就是「本机」。
  static const String localSourceId = 'local';

  /// 把一本已入库的书拍成快照。收藏只可能发生在播放页，那时书必然在库里。
  factory FavMeta.ofBook(BookAudio book, {int? atMillis}) {
    // 本地音乐 / 单曲下载：占位 id 不是「源前缀 + 源站 id」，按首字母切前缀
    // 会把 `local:...` 切成 `ocal:...` 并把源记成回声（Issue #10c：收藏后
    // 元数据损坏、回放恢复找不到文件）。整串原样留在 [remoteId] 里。
    final isLocal = book.id.startsWith(LocalTrack.ridPrefix);
    final sourceId = isLocal
        ? localSourceId
        : (RemoteBook.sourceOfLocalId(book.id) ?? RemoteBook.echo);
    return FavMeta(
      id: book.id,
      sourceId: sourceId,
      remoteId: isLocal
          ? book.id
          : (book.id.length > 1 ? book.id.substring(1) : book.id),
      title: book.title,
      artist: book.artist,
      cover: book.cover,
      total: book.total,
      rid: book.episodes.isEmpty ? '' : book.episodes.first.rid,
      atMillis: atMillis ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 还原成补集表用的 [RemoteBook]。
  ///
  /// 只带得出源站 id 与展示信息：集表由各家 catalog 现取（见
  /// `main.dart` 的 `_adoptFromRemoteBook`）。[rid] 一并带出去，歌曲因此
  /// 不必再走一次「歌名 + 歌手」回搜。
  RemoteBook toRemoteBook() => RemoteBook(
    id: remoteId,
    title: title,
    artist: artist,
    author: '',
    cover: cover,
    desc: '',
    categoryId: '',
    sourceId: sourceId,
    episodeCount: total,
    rid: rid,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'source': sourceId,
    'rid': remoteId,
    'title': title,
    'artist': artist,
    'cover': cover,
    'total': total,
    'play': rid,
    'at': atMillis,
  };

  static bool hasValidJsonShape(Object? raw) {
    if (raw is! Map || raw.keys.any((key) => key is! String)) return false;
    final m = Map<String, Object?>.from(raw);
    final id = m['id'];
    if (id is! String || id.isEmpty) return false;
    if (m['source'] is! String || (m['source'] as String).isEmpty) return false;
    for (final key in <String>['rid', 'title', 'artist', 'cover', 'play']) {
      if (m.containsKey(key) && m[key] is! String) return false;
    }
    for (final key in <String>['total', 'at']) {
      if (m.containsKey(key) && m[key] is! int) return false;
    }
    return true;
  }

  static FavMeta? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final m = raw.cast<String, Object?>();
    final id = '${m['id'] ?? ''}';
    if (id.isEmpty) return null;
    final isLocal = id.startsWith(LocalTrack.ridPrefix);
    final rawSource = '${m['source'] ?? ''}';
    final rawRid = '${m['rid'] ?? ''}';
    // 老版本 / 老备份里本地曲目被错记成「回声 + ocal:...」：认得出来就顺手
    // 修回原样，收藏页与回放恢复都不必再兼容这种坏行。
    final brokenLocal =
        isLocal && (rawSource == RemoteBook.echo || rawRid.startsWith('ocal:'));
    return FavMeta(
      id: id,
      // 老备份里可能缺源字段：认本地 id 的前缀，认不出来就当回声。
      sourceId: isLocal || brokenLocal
          ? localSourceId
          : (rawSource.isEmpty
                ? (RemoteBook.sourceOfLocalId(id) ?? RemoteBook.echo)
                : rawSource),
      remoteId: isLocal
          ? id
          : (rawRid.isEmpty ? (id.length > 1 ? id.substring(1) : id) : rawRid),
      title: '${m['title'] ?? ''}',
      artist: '${m['artist'] ?? ''}',
      cover: '${m['cover'] ?? ''}',
      total: m['total'] is num ? (m['total'] as num).toInt() : 0,
      rid: '${m['play'] ?? ''}',
      atMillis: m['at'] is num ? (m['at'] as num).toInt() : 0,
    );
  }
}

/// 收藏快照的读写：一条 JSON 一行，落在 `fav.books.meta`。
///
/// 与 `fav.books`（裸 id 列表）分开存而不是改它的类型：那个键已经被备份、
/// 被老版本、被一堆测试当成「字符串列表」用，改结构就得同时兼容三边。
/// 这里只做加法 —— `favs` 仍是「收没收」的唯一权威，本文件只回答「长什么样」。
/// 坏行跳过：一条读不出来的行不该让整份收藏消失。
class FavStore {
  static const String prefsKey = 'fav.books.meta';

  static Future<Map<String, FavMeta>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return decode(prefs.getStringList(prefsKey));
  }

  /// 纯解析：测试与备份校验共用，不碰 prefs。
  static Map<String, FavMeta> decode(List<String>? rows) {
    final out = <String, FavMeta>{};
    for (final raw in rows ?? const <String>[]) {
      try {
        final decoded = jsonDecode(raw);
        if (!FavMeta.hasValidJsonShape(decoded)) continue;
        final meta = FavMeta.fromJson(decoded);
        if (meta == null) continue;
        out[meta.id] = meta;
      } on FormatException {
        continue;
      }
    }
    return out;
  }

  static Future<void> save(Iterable<FavMeta> rows) async {
    final prefs = await SharedPreferences.getInstance();
    final values = <String>[for (final row in rows) jsonEncode(row.toJson())];
    if (values.isEmpty) {
      await prefs.remove(prefsKey);
      return;
    }
    await prefs.setStringList(prefsKey, values);
  }
}
