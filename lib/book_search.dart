import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:shared_preferences/shared_preferences.dart';

import 'bili_catalog.dart';
import 'kuwo_catalog.dart';
import 'mf_hub.dart';
import 'music_netease.dart';
import 'qtfm_catalog.dart';
import 'query.dart';
import 'remote_catalog.dart';

/// 一次「听书面」检索的产物。
class BookSearchHits {
  const BookSearchHits({
    this.songs = const <RemoteBook>[],
    this.books = const <RemoteBook>[],
    this.terms = const <String>[],
  });

  /// 网易云那一路（听歌）。只有 [BookSearchService.search] 的 includeSongs
  /// 为真时才有内容；听书结果面不要它。
  final List<RemoteBook> songs;

  /// 五家有声书源站合并、去重、按相关度排好的书目。
  final List<RemoteBook> books;

  /// 实际发给源站的检索词（原词 + 拆词 + 拼音扩展），表头拿它如实回显。
  final List<String> terms;
}

/// 五路并行检索：网易云（歌）+ 回声 / 酷我听书 / 蜻蜓 / B 站（书）。
///
/// 为什么抽成一处：听书那一页（SearchView）和音乐搜索页里的「听书」结果面
/// （ui/book_search_surface.dart）要的是同一份取数 —— 拆词、拼音回填、去重键、
/// 相关度排序这四件事只要有一处漂了，同一句关键词在两个入口就会给出不同的名次
/// 和不同的条数。两处共用这一个 [search]，两边都只管画。
class BookSearchService {
  BookSearchService({
    RemoteCatalog? remote,
    KuwoCatalog? kuwo,
    QtfmCatalog? qtfm,
    BiliCatalog? bili,
    NeteaseCatalog? netease,
    this.mfHub,
  }) : remote = remote ?? RemoteCatalog(HttpClient()),
       kuwo = kuwo ?? KuwoCatalog(HttpClient()),
       qtfm = qtfm ?? QtfmCatalog(HttpClient()),
       bili = bili ?? BiliCatalog(HttpClient()),
       netease = netease ?? NeteaseCatalog(NeteaseClient());

  final RemoteCatalog remote;
  final KuwoCatalog kuwo;
  final QtfmCatalog qtfm;
  final BiliCatalog bili;
  final NeteaseCatalog netease;

  /// 宿主持有的听书插件运行时；本服务只借用，不负责关闭它。
  final MfHub? mfHub;

  /// 已经收过口没有。收口只该发生一次：五个 catalog 各自握着一个 HttpClient，
  /// 重复关在部分替身实现上会抛（真机上是 keep-alive 连接池重复 close）。
  bool _disposed = false;

  /// 关掉五路 catalog 的连接池。
  ///
  /// 为什么要显式收：这五个客户端是**长活**的（HttpClient 默认带 keep-alive，
  /// 不会因为一次 [search] 结束就自己断开），而听书面每换一次词都只调 search、
  /// 从不碰它们。没有这个方法，页面关掉之后连接一直挂到进程结束 ——
  /// 搜索页反复开关就是反复漏连接池。
  ///
  /// 谁建的谁负责关：外部注入的 catalog 也一并关（[BookSearchService] 是它们
  /// 的所有者，见构造函数的 `?? ...(HttpClient())`），但外部注入的 **service**
  /// 不归页面关（见 ui/book_search_surface.dart 的 dispose）。
  ///
  /// 重复调用安全：`_disposed` 挡住第二次；各 catalog 的 dispose 内部也对
  /// 「测试注入的假 client 不接受 close」做了兜底。
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    remote.dispose();
    kuwo.dispose();
    qtfm.dispose();
    bili.dispose();
    netease.dispose();
    // mfHub 由宿主（Shell）持有并 dispose，这里绝不关它。
  }

  /// 关键词 → 结果。任一路挂掉只当它返回空，不牵连其它源站。
  ///
  /// [dictionary] 是拼音扩展的词表（本应用已知的检索词与演播者名）；
  /// [includeSongs] 为真时顺带问网易云那一路（听书页要「歌曲」那一段）。
  /// [includeBili] 关掉可以让只想要书的两家/三家时少一次慢请求。
  Future<BookSearchHits> search(
    String keyword, {
    List<String> dictionary = const <String>[],
    bool includeSongs = false,
    bool includeBili = true,
  }) =>
      _search(
        keyword,
        dictionary: dictionary,
        includeSongs: includeSongs,
        includeBili: includeBili,
        includeMf: true,
      );

  /// 仅检索内置有声书源（不调用听书插件），供增量上屏和「内置源」筛选使用。
  Future<BookSearchHits> searchBuiltin(
    String keyword, {
    List<String> dictionary = const <String>[],
    bool includeSongs = false,
    bool includeBili = true,
  }) =>
      _search(
        keyword,
        dictionary: dictionary,
        includeSongs: includeSongs,
        includeBili: includeBili,
        includeMf: false,
      );

  Future<BookSearchHits> _search(
    String keyword, {
    required List<String> dictionary,
    required bool includeSongs,
    required bool includeBili,
    required bool includeMf,
  }) async {
    // 源站只认一个整串，所以先把输入拆开、把拼音翻回汉字。
    // 「三国 单田芳」拆成两个词各问一次；「sxj」翻成「三侠剑」再问。
    final terms = Query.terms(keyword);
    final queries = <String>{...terms, ...Query.expand(keyword, dictionary)}
        .where((t) => t.trim().isNotEmpty)
        .take(Query.maxTerms + 1)
        .toList(growable: false);
    // 主查询词优先取汉字词：拼音串（sxj）对回声、酷我听书都没意义，
    // 拿它当主词等于白打两次请求。
    final head = queries.firstWhere(
      (t) => RegExp(r'[\u4e00-\u9fa5]').hasMatch(t),
      orElse: () => keyword.trim(),
    );

    // 各路并行问，任一挂掉都不影响其它 —— 用「各自返回空」代替整体失败。
    final results = await Future.wait(<Future<List<RemoteBook>>>[
      // 第 0 路可能是听歌：只取 10 首，歌名短、重复多，多取只会把列表堆满。
      if (includeSongs)
        netease.search(head, limit: 10).catchError((_) => const <RemoteBook>[]),
      // 插件听书结果与内置源站一视同仁：挂掉只当它返回空。
      if (includeMf && mfHub != null)
        mfHub!.searchBooks(
          head,
          limitPerPlugin: 10,
          perPluginTimeout: const Duration(milliseconds: 3000),
        ).catchError((_) => const <RemoteBook>[]),
      remote.search(head, pageSize: 12).catchError((_) => const <RemoteBook>[]),
      for (final q in queries)
        kuwo.searchTingshu(q, limit: 8).catchError((_) => const <RemoteBook>[]),
      // 蜻蜓并进主查询词这一路：它的接口最稳（无签名无登录），回声或酷我
      // 哪边抽风时，用户至少还能搜到东西。
      qtfm.search(head, limit: 8).catchError((_) => const <RemoteBook>[]),
      // B 站单独一路：它要先过标题/时长过滤，能留下的本来就不多。翻满是串行
      // 请求（一页 50 条），limit 给到 1000 等于把 20 页全扫一遍，整张表会被它
      // 拖到十几秒 —— 所以只翻前 4 页、封顶 2.5s；风控或没搜到都不影响其它源。
      if (includeBili)
        bili
            .search(
              head,
              limit: 40,
              maxPages: 4,
              budget: const Duration(milliseconds: 2500),
            )
            .catchError((_) => const <RemoteBook>[]),
    ]);
    final songs = includeSongs ? results.first : const <RemoteBook>[];
    final merged = <RemoteBook>[
      for (final list in results.skip(includeSongs ? 1 : 0)) ...list,
    ];
    // 只按「同名同演播者」去重，绝不再拿本地书目把在线结果筛掉 ——
    // 那样会出现「源站明明有，列表里却没有」的假空。
    final seen = <String>{};
    final hits = <RemoteBook>[];
    for (final r in merged) {
      if (!seen.add(Query.bookKey(r.title, r.artist))) continue;
      hits.add(r);
    }
    // 相关度优先，同分才看源站热度：搜「单田芳」时他的书该排在别的杂书前面，
    // 而不是被一本播放量更高的无关书目顶下去。
    hits.sort((a, b) {
      final byScore = Query.score(
        b.title,
        b.artist,
        queries,
      ).compareTo(Query.score(a.title, a.artist, queries));
      if (byScore != 0) return byScore;
      return b.heat.compareTo(a.heat);
    });
    // 单集专辑把那一集的名字补上（每条一次 albuminfo，只补前几条）。
    final filled = await kuwo.enrichSingles(hits, max: 4);
    return BookSearchHits(songs: songs, books: filled, terms: queries);
  }
}

/// 听书面搜过的词（本地 prefs，15 条上限，新的在前）。
///
/// 音乐面与听书面各存一份：两边搜的是两回事（歌名 vs 书名/演播者），混在
/// 一起时点一个歌名会掉进听书面，反而更费事。
class BookSearchHistory {
  static const String prefsKey =
      'book.search.'
      'history.v1';
  static const int limit = 15;

  /// 宿主（搜索框回车 / 点种子词）与听书面各活在各的 State 里，靠这个
  /// 通知把「刚记下的词」同步过去，免得同一份历史出现两个口径。
  static final ValueNotifier<List<String>> notifier =
      ValueNotifier<List<String>>(const <String>[]);

  static Future<List<String>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(prefsKey) ?? const <String>[];
      notifier.value = list;
      return list;
    } catch (_) {
      return const <String>[];
    }
  }

  static Future<List<String>> remember(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return load();
    final list = [...await load()]..remove(kw);
    list.insert(0, kw);
    final next = list.length > limit ? list.sublist(0, limit) : list;
    notifier.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(prefsKey, next);
    } catch (_) {
      // 写不进去只影响下次的空态，不拦这次检索。
    }
    return next;
  }

  static Future<void> clear() async {
    notifier.value = const <String>[];
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(prefsKey);
    } catch (_) {
      // 同 remember。
    }
  }
}

/// 听书热搜：酷我听书的 `/api/v2/search/hotWord`（2026-11-04 实测可用）。
///
/// 只取标题级热词：`data.topData.word` 与 `data.searchData[].word`。喜马拉雅
/// /蜻蜓/回声的热词接口都 404 或 403，所以这里只有一家 —— 取不回来就当空表，
/// 空态退回演播者种子。
class BookHotWords {
  static const String _endpoint =
      'http://tingshu.kuwo.cn/api/v2/search/hotWord';

  static const Duration ttl = Duration(minutes: 30);
  static List<String>? _cached;
  static DateTime? _at;

  /// 只读缓存，不发网。
  static List<String> peek() {
    final at = _at;
    if (_cached == null || at == null) return const <String>[];
    if (DateTime.now().difference(at) > ttl) return const <String>[];
    return _cached!;
  }

  static Future<List<String>> ensure() async {
    final hit = peek();
    if (hit.isNotEmpty) return hit;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client
          .getUrl(Uri.parse(_endpoint))
          .timeout(const Duration(seconds: 8));
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
      );
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final body = await resp
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 8));
      final words = parseHotWords(body);
      _cached = words;
      _at = DateTime.now();
      return words;
    } catch (_) {
      return const <String>[];
    } finally {
      client.close(force: true);
    }
  }

  /// 纯解析：`data.topData.word` + `data.searchData[].word`，去重保序。
  static List<String> parseHotWords(String body) {
    Object? raw;
    try {
      raw = jsonDecode(body);
    } catch (_) {
      return const <String>[];
    }
    final data = raw is Map ? raw['data'] : null;
    if (data is! Map) return const <String>[];
    final out = <String>[];
    void take(Object? v) {
      final w = '$v'.trim();
      if (w.isEmpty || w == 'null' || out.contains(w)) return;
      out.add(w);
    }

    final top = data['topData'];
    if (top is Map) take(top['word']);
    final list = data['searchData'];
    if (list is List) {
      for (final e in list) {
        if (e is Map) take(e['word']);
      }
    }
    return out.length > 12 ? out.sublist(0, 12) : out;
  }
}
