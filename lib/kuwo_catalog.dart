import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'dart:io';

import 'models.dart';
import 'remote_catalog.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// 酷我（kw.kuwo.cn）远程目录：第二个搜索源。
///
/// 回声只覆盖自家一个站，库里没有的书就搜不到。酷我是完全独立的一套：
///
///   GET http://search.kuwo.cn/r.s?all=KW&ft=album&itemset=web_2013&client=kt
///       &pn=0&rn=N&rformat=json&encoding=utf8        → albumlist[]
///       每项含 albumid / name / artist / pic / info / musiccnt
///   GET 同上 but ft=music                             → abslist[]
///       每项含 MUSICRID / SONGNAME / ALBUM / ALBUMID / DURATION
///
/// 专辑详情接口（`www/api/www/album/albumInfo`、`m.kuwo.cn/.../album/info`）
/// 一律要求 CSRF 令牌，实测拿不到；但 `ft=music` 是开放的，所以「整本集表」
/// 改用「按 ALBUMID 过滤单曲搜索结果」拼出来 —— 少一次签名，也少一个坑。
///
/// 一个必须处理的历史包袱：酷我 r.s 返回的是**单引号 JSON**，`jsonDecode` 会
/// 直接抛 FormatException，所以这里自带一个宽松解码器 [decodeLoose]。
/// ─────────────────────────────────────────────────────────────────────────────

class KuwoCatalog {
  KuwoCatalog(this._client);

  final HttpClient _client;

  static const base = 'http://search.kuwo.cn';

  /// 酷我听书搜索口（有声书库，与音乐站是两个后端）。
  static const _tingshuSearch =
      'http://tingshu.kuwo.cn/tingshu/api/search/Search';

  /// 客户端版本号：酷我接口把它当「渠道标识」用，缺了会降级。
  static const _tsVersion = '9.1.0.0';

  static const _timeout = Duration(seconds: 8);

  static const _ua =
      'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  /// 专辑搜索。返回的 RemoteBook 用 albumid 当 id，episodeCount 取 musiccnt。
  Future<List<RemoteBook>> search(String keyword, {int limit = 12}) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final body = await _get(
      '$base/r.s?all=${Uri.encodeQueryComponent(kw)}&ft=album'
      '&itemset=web_2013&client=kt&pn=0&rn=$limit'
      '&rformat=json&encoding=utf8',
    );
    return parseKuwoAlbums(decodeLoose(body));
  }

  /// 把音乐站搜索响应映射成 RemoteBook 列表（纯函数，便于单测）。
  static List<RemoteBook> parseKuwoAlbums(Map<String, dynamic> map) {
    final list = map['albumlist'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map(
          (e) => RemoteBook(
            id: '${e['albumid'] ?? ''}'.trim(),
            title: _clean('${e['name'] ?? ''}'),
            artist: prettyArtist(_clean('${e['artist'] ?? ''}')),
            author: '',
            cover: '${e['pic'] ?? ''}'.trim(),
            desc: _clean('${e['info'] ?? ''}'),
            categoryId: '',
            sourceId: RemoteBook.kuwo,
            episodeCount: int.tryParse('${e['musiccnt'] ?? ''}') ?? 0,
            // 不带 heat：这一路返回的 PLAYCNT 只有两位数，量纲和听书的
            // playCnt 差五个数量级，混排会把音乐站的书全压到底部。
          ),
        )
        .where((b) => b.id.isNotEmpty && b.id != '0' && b.title.isNotEmpty)
        .toList(growable: false);
  }

  /// 拉整本集表。
  ///
  /// 两条腿一起走，因为各自都残缺：
  ///
  /// * 专辑详情页（Nuxt SSR）：`window.__NUXT__` 里的 musiclist 顺序正确、
  ///   小专辑也不漏，但只渲染首页 50 条；albumInfo 接口要 CSRF 令牌，拿不到。
  /// * 单曲搜索 `ft=music`：能翻页拿全，但只覆盖「搜得出来」的歌，冷门专辑
  ///   （1~13 集那种）一条都搜不到。
  ///
  /// 所以：详情页的 rid 打头（顺序可信），搜索结果按集号补在后面，名字取搜索
  /// 结果里的歌名，搜不到就退化成「第 N 集」。
  Future<BookAudio> loadBook(RemoteBook book) async {
    // 先走 albuminfo 整本直取 —— 它给的集表是全的、顺序也是正的。
    // 拿不到（下架 / 接口抽风）再退回「详情页 SSR 定序 + 关键词搜索补名」。
    try {
      final full = await _albumTracks(book);
      if (full.length >= 3) return _toAudio(book, full);
    } catch (_) {
      // 落回下面的兜底路径
    }
    final detail = await _detailRids(book.id);
    final rows = await _searchRows(book);
    // 详情页已经确认了「这本书就是这个 albumid」，那么补全时只认同一专辑的
    // 歌；否则「专辑名包含书名」的宽松匹配会把别的演播者的版本也吸进来
    // （实测 142 集的隋唐演义能被凑成 449 集）。
    final strict = detail.isNotEmpty;
    final scoped = strict
        ? rows.where((r) => r['albumId'] == book.id).toList()
        : rows;
    final picked = pickEpisodes(scoped, book, allowNameFallback: !strict);
    final byRid = <String, Map<String, dynamic>>{
      for (final e in picked) '${e['rid']}': e,
    };

    // 搜索来的集表是整本（详情页 SSR 只渲染前 50 条，且是倒序），所以以它为主线；
    // 详情页只在搜索没结果时兜底。
    final order = <String>[];
    final seen = <String>{};
    for (final e in picked) {
      final rid = '${e['rid']}';
      if (seen.add(rid)) order.add(rid);
    }
    for (final rid in detail) {
      if (seen.add(rid)) order.add(rid);
    }
    // 源站自己报了总集数时以它为准，多出来的都是串台的。
    final cap = book.episodeCount;
    if (cap > 0 && order.length > cap) order.removeRange(cap, order.length);
    if (order.isEmpty) {
      throw const RemoteCatalogException('酷我没有可取的回目');
    }

    final episodes = <Map<String, dynamic>>[
      for (var i = 0; i < order.length; i++)
        {
          'index': i + 1,
          'rid': order[i],
          'name': byRid[order[i]]?['name'] ?? '第 ${i + 1} 集',
          'duration': byRid[order[i]]?['duration'] ?? 0,
        },
    ];
    return _toAudio(book, fixReversedTracks(episodes));
  }

  /// ── 酷我听书（tingshu.kuwo.cn）────────────────────────────────────────────
  ///
  /// 音乐站的专辑库只有零星搬运（单田芳 6 张），听书站是专门的有声书库：
  /// 实测单田芳 251 部、三侠剑 54、白眉大侠 30、相声 212，且 vip 字段全为 0。
  ///
  ///   GET tingshu/api/search/Search?pn=1&rn=N&type=album&version=9.1.0.0
  ///       &kweexVersion=1.0.2&wd=KW
  ///       → data.total / data.data[]，含 albumId、albumName、artistName、
  ///         coverImg、songTotal、vip（标准双引号 JSON，不用宽松解码）
  ///   GET search.kuwo.cn/r.s?stype=albuminfo&albumid=ALBUM&pn=&rn=200&…&sortby=3
  ///       → songnum（总集数）/ musiclist[]，含 musicrid、name、duration
  ///
  /// 集表的 rid 是纯数字，和音乐站同一条解析链路，所以播放侧不用改。
  Future<List<RemoteBook>> searchTingshu(
    String keyword, {
    int limit = 12,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final body = await _get(
      '$_tingshuSearch?pn=1&rn=$limit&type=album&version=$_tsVersion'
      '&kweexVersion=1.0.2&wd=${Uri.encodeQueryComponent(kw)}',
      accept: 'application/json',
    );
    final map = decodeLoose(body);
    return parseTingshuAlbums(map);
  }

  /// 把听书搜索响应映射成 RemoteBook 列表（纯函数，便于单测）。
  static List<RemoteBook> parseTingshuAlbums(Map<String, dynamic> map) {
    final data = map['data'];
    final list = data is Map ? data['data'] : null;
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map(
          (e) => RemoteBook(
            id: '${e['albumId'] ?? ''}'.trim(),
            title: _clean('${e['albumName'] ?? ''}'),
            artist: prettyArtist(_clean('${e['artistName'] ?? ''}')),
            author: '',
            cover: '${e['coverImg'] ?? ''}'.trim(),
            desc: _clean('${e['title'] ?? ''}'),
            categoryId: '',
            sourceId: RemoteBook.kuwoTs,
            episodeCount: int.tryParse('${e['songTotal'] ?? ''}') ?? 0,
            // playCnt 是站方统计的真播放量（字符串数字），首页榜单按它排。
            heat: int.tryParse('${e['playCnt'] ?? ''}') ?? 0,
          ),
        )
        .where((b) => b.id.isNotEmpty && b.title.isNotEmpty)
        .toList(growable: false);
  }

  /// 拉整本集表：albuminfo 自带 songnum，按 rn=200 翻页即可拿全。
  Future<BookAudio> loadTingshuBook(RemoteBook book) async {
    final rows = await _albumTracks(book);
    if (rows.isEmpty) {
      throw const RemoteCatalogException('酷我听书没有可取的回目');
    }
    return _toAudio(book, rows);
  }

  /// 给单集专辑补上那一集自己的名字和时长。
  ///
  /// 源站把热门单段音频也建成了「专辑」：albuminfo 的 musiclist 只有一条，
  /// 它的 name 才是真名（实测《大上寿》带返场），专辑名下的是编辑起的标题
  /// （《郭德纲于谦超清相声伴眠专享》）。一次 albuminfo 就够，不必翻页。
  ///
  /// 失败就把原对象还回去 —— 「补名字」是锦上添花，不该拖垮整页。
  Future<RemoteBook> fetchSingleTrack(RemoteBook book) async {
    if (!book.isSingle) return book;
    try {
      final map = decodeLoose(await _get(_albumInfo(book.id, page: 0)));
      // 这里不跑 trimBumpers：单集专辑只有一条音轨，若它只有 30 秒，剔掉就
      // 什么都不剩 —— 对单集来说那一条就是正文，不是片头。
      final tracks = parseTingshuTracks(map);
      if (tracks.isEmpty) return book;
      final t = tracks.first;
      return book.copyWith(
        trackTitle: '${t['name'] ?? ''}'.trim(),
        trackSeconds: (t['duration'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return book;
    }
  }

  /// 并发给列表里前 [max] 个单集补曲目名，保持原有顺序。
  ///
  /// 一次 albuminfo 只补一本，必须限量：首页单集区最多 8 本，8 个并发实测
  /// 0.6s 内回来；把整页上百本一起补就成了拿用户手机打源站。
  Future<List<RemoteBook>> enrichSingles(
    List<RemoteBook> books, {
    int max = 8,
  }) async {
    final tasks = <Future<RemoteBook>>[];
    var started = 0;
    for (final b in books) {
      if (b.isSingle && started < max) {
        started++;
        tasks.add(fetchSingleTrack(b));
      } else {
        tasks.add(Future.value(b));
      }
    }
    return Future.wait(tasks);
  }

  /// 按 songnum 一页 200 条翻到底，返回整本集表：已摆正顺序、已按总集数截断。
  ///
  /// 这是最完整的一条取集表路。实测 101176《白眉大侠》songnum=320，
  /// pn0 是「白眉大侠0001..0200」、pn1 是「0201..0320」，rid 与回目一一对应；
  /// 而按关键词翻 4 页 400 条只能从 6047 条搜索结果里凑到 123 集。
  /// 页数上限 40 页（40×200=8000 集）是防源站抽风的硬顶：实测最大的合集类
  /// 专辑 2765 集只要 14 页，正常书 2 页内到底。
  Future<List<Map<String, dynamic>>> _albumTracks(RemoteBook book) async {
    final rows = <Map<String, dynamic>>[];
    final seen = <String>{};
    var total = book.episodeCount;
    var maxPages = 8;
    for (var page = 0; page < maxPages; page++) {
      final body = await _get(_albumInfo(book.id, page: page));
      final map = decodeLoose(body);
      total = int.tryParse('${map['songnum'] ?? ''}') ?? total;
      if (total > 0) {
        maxPages = (total / 200).ceil() + 1;
        if (maxPages > 40) maxPages = 40;
      }
      final parsed = parseTingshuTracks(map);
      if (parsed.isEmpty) break;
      for (final t in parsed) {
        final rid = t['rid'] as String;
        if (!seen.add(rid)) continue;
        rows.add(t);
      }
      if (total > 0 && rows.length >= total) break;
    }

    // 这里不再跑 fixReversedTracks：albuminfo 的 sortby=3 已经把名字和 rid
    // 一一对齐（实测 101176/4424322/94570766 三本 rid 均递增），再按 rid
    // 重排只会在「名字正确但 rid 发号递减」的专辑上把顺序改错。
    // 名字不可信的那条路在 loadBook 的搜索分支，那里仍然要它。
    final fixed = trimBumpers(rows);
    // 源站报了总集数时以它为准 —— 但只在「多出一点点」时才算串台/试听片。
    // 多出一大截说明是 songnum 报小了，这时候照它截会把真回目砍掉，
    // 宁可多显示几条也不能丢正文。
    final excess = total > 0 ? fixed.length - total : 0;
    final looksLikeStray = excess > 0 && excess <= (total * 0.05).ceil() + 2;
    final capped = looksLikeStray ? fixed.sublist(0, total) : fixed;
    return [
      for (var i = 0; i < capped.length; i++) {...capped[i], 'index': i + 1},
    ];
  }

  /// 纠正「名字倒贴、音轨正序」的专辑。
  ///
  /// 实测 101176《白眉大侠》：musiclist 首条名字是「第 1 集」、musicrid 580137，
  /// 但 580137 的音频只有 11 秒（提示音），而 579818 的音频标签才是
  /// 「白眉大侠0001」、时长 1611 秒。名字递增、音轨数值递减 —— 方向相反，
  /// 用户听到的就是「第 1 集」里放着最后一回。
  ///
  /// 只认这一种强信号：回次全部可读且严格递增，同时 rid 数值严格递减。
  /// 处理方式是按 rid 升序重排（rid 跟 duration 一起走，它们才是音频本体），
  /// 名字按回次升序重贴回去。
  @visibleForTesting
  static List<Map<String, dynamic>> fixReversedTracks(
    List<Map<String, dynamic>> rows,
  ) {
    if (rows.length < 3) return rows;

    final nos = <int>[];
    for (final r in rows) {
      final n = _chapterOf('${r['name'] ?? ''}');
      if (n == null) return rows;
      nos.add(n);
    }

    final rids = <int>[];
    for (final r in rows) {
      final v = int.tryParse('${r['rid']}');
      if (v == null) return rows;
      rids.add(v);
    }

    bool ascending(List<int> v) {
      for (var i = 1; i < v.length; i++) {
        if (v[i] <= v[i - 1]) return false;
      }
      return true;
    }

    bool descending(List<int> v) {
      for (var i = 1; i < v.length; i++) {
        if (v[i] >= v[i - 1]) return false;
      }
      return true;
    }

    // 名字与音轨方向相反才算错位：任一方向递增、另一方向递减。
    final reversed =
        (ascending(nos) && descending(rids)) ||
        (descending(nos) && ascending(rids));
    if (!reversed) return rows;

    final byRid = List<Map<String, dynamic>>.of(rows)
      ..sort(
        (a, b) => int.parse('${a['rid']}').compareTo(int.parse('${b['rid']}')),
      );
    final byName = List<Map<String, dynamic>>.of(rows)
      ..sort(
        (a, b) =>
            _chapterOf('${a['name']}')!.compareTo(_chapterOf('${b['name']}')!),
      );

    return [
      for (var i = 0; i < byRid.length; i++)
        {...byRid[i], 'name': byName[i]['name'], 'index': i + 1},
    ];
  }

  /// 掐掉专辑两头的导流片段。
  ///
  /// 实测「三侠剑 | 单田芳经典」401 集，末条「搜索单田芳，收听更多经典评书」
  /// 是推广音（60 秒以内、名字里没有回次）。首条「单田芳经典评书——《三侠剑》」
  /// 名字同样读不出回次，但它有 1507 秒，是正文头一回，必须留。
  /// 所以判据只有两条同时满足才掐：回次读不出 + 时长明确短于 90 秒。
  /// 时长未知（0）的一律留着，宁可多一条也不砍正文。
  @visibleForTesting
  static List<Map<String, dynamic>> trimBumpers(
    List<Map<String, dynamic>> rows,
  ) {
    bool bumper(Map<String, dynamic> r) {
      if (_chapterOf('${r['name'] ?? ''}') != null) return false;
      // albuminfo 的 duration 有时是数字、有时是字符串（'1507'），不能直接强转。
      final raw = r['duration'];
      final dur = raw is num ? raw.toInt() : int.tryParse('${raw ?? ''}') ?? 0;
      return dur > 0 && dur < 90;
    }

    var start = 0;
    while (start < rows.length && bumper(rows[start])) {
      start++;
    }
    var end = rows.length;
    while (end > start && bumper(rows[end - 1])) {
      end--;
    }
    if (start == 0 && end == rows.length) return rows;
    if (end <= start) return rows;
    return rows.sublist(start, end);
  }

  /// 从回目名里读回次，读不出返回 null。
  static int? _chapterOf(String name) {
    final a = RegExp(r'第\s*(\d{1,4})\s*[回集]').firstMatch(name);
    if (a != null) return int.tryParse(a.group(1)!);
    final b = RegExp(r'[一-鿿]\s*(\d{1,4})\s*$').firstMatch(name);
    if (b != null) return int.tryParse(b.group(1)!);
    return null;
  }

  /// 把 albuminfo 的 musiclist 映射成 [{rid, name, duration}]（纯函数）。
  ///
  /// 听书专辑的 `musicrid` 是纯数字（音乐站是 `MUSIC_xxx`），这里统一去掉
  /// 前缀，播放链路只认纯数字。
  static List<Map<String, dynamic>> parseTingshuTracks(
    Map<String, dynamic> map,
  ) {
    final list = map['musiclist'];
    if (list is! List) return const [];
    return [
      for (final e in list.whereType<Map>())
        if ('${e['musicrid'] ?? ''}'.trim().isNotEmpty)
          {
            'rid': '${e['musicrid'] ?? ''}'.trim().replaceFirst('MUSIC_', ''),
            'name': _clean('${e['name'] ?? ''}'),
            'duration': int.tryParse('${e['duration'] ?? ''}') ?? 0,
          },
    ];
  }

  /// albuminfo 的分页地址。`sortby=3` 是按集序升序，去掉它会乱序。
  static String _albumInfo(String albumId, {required int page}) =>
      '$base/r.s?stype=albuminfo&loginUid=0&loginSid=null'
      '&prod=kwplayer_ar_$_tsVersion&bkprod=kwbook_ar_$_tsVersion'
      '&source=kwplayer_ar_${_tsVersion}_t18.apk'
      '&bksource=kwbook_ar_${_tsVersion}_t18.apk'
      '&corp=kuwo&albumid=$albumId&pn=$page&rn=200'
      '&show_copyright_off=1&vipver=MUSIC_${_tsVersion}_BCS17'
      '&mobi=1&sortby=3&iskwbook=1';

  /// 翻页搜单曲，最多 4 页（400 条）——再多就是别的书了。
  Future<List<Map<String, String>>> _searchRows(RemoteBook book) async {
    final kw = '${book.title} ${book.artist}'.trim();
    final collected = <Map<String, String>>[];
    for (var page = 0; page < 4; page++) {
      final body = await _get(
        '$base/r.s?all=${Uri.encodeQueryComponent(kw)}&ft=music'
        '&itemset=web_2013&client=kt&pn=$page&rn=100'
        '&rformat=json&encoding=utf8',
      );
      final map = decodeLoose(body);
      final rows = map['abslist'];
      if (rows is! List || rows.isEmpty) break;
      for (final row in rows.whereType<Map>()) {
        final musicId = '${row['MUSICRID'] ?? ''}'.trim();
        if (musicId.isEmpty) continue;
        collected.add({
          'musicId': musicId,
          'name': _clean('${row['SONGNAME'] ?? ''}'),
          'albumId': '${row['ALBUMID'] ?? ''}'.trim(),
          'album': _clean('${row['ALBUM'] ?? ''}'),
          'duration': '${row['DURATION'] ?? '0'}'.trim(),
        });
      }
      final total = int.tryParse('${map['TOTAL'] ?? ''}') ?? 0;
      if (total <= 0 || collected.length >= total) break;
    }
    return collected;
  }

  BookAudio _toAudio(RemoteBook book, List<Map<String, dynamic>> episodes) =>
      BookAudio.fromJson(book.localId, {
        'title': book.title,
        'artist': book.artist,
        'total': episodes.length,
        'cover': book.cover,
        'episodes': episodes,
      });

  /// 从专辑详情页的 __NUXT__ 里按顺序抠出曲目 rid。
  ///
  /// 页面里的曲目对象是压缩过的（`musicrid:"MUSIC_398926325"`），rid 是其中
  /// 唯一稳定且不依赖变量别名的字段，所以只认它，顺序就是专辑顺序。
  Future<List<String>> _detailRids(String albumId) async {
    try {
      final html = await _get(
        'https://www.kuwo.cn/album_detail/$albumId',
        accept: 'text/html',
        referer: 'https://www.kuwo.cn/',
      );
      final seen = <String>{};
      final out = <String>[];
      for (final m in RegExp(
        r'musicrid\s*:\s*\\?"MUSIC_(\d{4,})\\?"',
      ).allMatches(html)) {
        final rid = m.group(1)!;
        if (seen.add(rid)) out.add(rid);
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// 从搜索结果里挑出属于这本书的那些歌，切成 episodes 结构。
  static List<Map<String, dynamic>> pickEpisodes(
    List<Map<String, String>> rows,
    RemoteBook book, {
    bool allowNameFallback = true,
  }) {
    var picked = rows.where((r) => r['albumId'] == book.id).toList();
    if (picked.isEmpty && allowNameFallback) {
      final key = book.title;
      picked = rows
          .where((r) => (r['album'] ?? '').replaceAll(' ', '').contains(key))
          .toList();
    }
    if (picked.isEmpty) return const [];
    final seen = <String>{};
    final ordered = <Map<String, String>>[];
    for (final r in picked) {
      if (seen.add(r['musicId']!)) ordered.add(r);
    }
    ordered.sort((a, b) {
      final na = _episodeNumber(a['name']!);
      final nb = _episodeNumber(b['name']!);
      if (na != null && nb != null && na != nb) return na.compareTo(nb);
      return 0;
    });
    return [
      for (var i = 0; i < ordered.length; i++)
        {
          'index': i + 1,
          // 播放链路只认纯数字 rid（source.dart: kuwoRid = ^\d+$）。
          'rid': ordered[i]['musicId']!.replaceFirst('MUSIC_', ''),
          'name': ordered[i]['name'],
          'duration': int.tryParse(ordered[i]['duration'] ?? '') ?? 0,
        },
    ];
  }

  /// 从「白眉大侠-107」「第1集_三侠剑」这类标题里抠出集号，用于排序。
  static int? _episodeNumber(String name) {
    final m =
        RegExp(r'第\s*(\d{1,4})\s*[回集章]').firstMatch(name) ??
        RegExp(r'(\d{1,4})').firstMatch(name);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// 酷我的文本里塞着 `&nbsp;`、`\u0026`、以及裸的 `\&` 三种转义
  /// （实测 artist 会返回「魏楚沅\&闻人听書_」这种），统一清掉。
  static String _clean(String raw) => raw
      .replaceAll('&nbsp;', ' ')
      .replaceAll('\\u0026', '&')
      .replaceAll('\\&', '&')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  Future<String> _get(
    String url, {
    String accept = '*/*',
    String? referer,
  }) async {
    final req = await _client.getUrl(Uri.parse(url)).timeout(_timeout);
    req.headers
      ..set(HttpHeaders.userAgentHeader, _ua)
      ..set(HttpHeaders.acceptHeader, accept);
    if (referer != null) {
      req.headers.set(HttpHeaders.refererHeader, referer);
    }
    final resp = await req.close().timeout(_timeout);
    if (resp.statusCode != 200) {
      throw RemoteCatalogException('HTTP ${resp.statusCode}');
    }
    return resp
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(_timeout);
  }

  /// 宽松 JSON：先按标准解析，失败则把单引号字符串翻成双引号再解析。
  ///
  /// 只处理酷我这一种形态（顶层对象、键为单引号字符串、值是字符串或数组），
  /// 不去写一个通用解析器 —— 那属于过度设计。
  static Map<String, dynamic> decodeLoose(String body) {
    final start = body.indexOf('{');
    final end = body.lastIndexOf('}');
    if (start < 0 || end <= start) {
      throw const RemoteCatalogException('源站返回的不是 JSON 对象');
    }
    final slice = body.substring(start, end + 1);
    try {
      final decoded = jsonDecode(slice);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // 落到下面的宽松路径。
    }
    final buf = StringBuffer();
    // 当前处在哪种引号里：' 或 "，null 表示在字符串外。
    // 早期版本只认单引号，遇到 {'k':"it's"} 这种混排会把撇号当成定界符，
    // 后面整段错位（生成非法 JSON 再抛 FormatException）。
    String? quote;
    var escaped = false;
    for (var i = 0; i < slice.length; i++) {
      final ch = slice[i];
      if (escaped) {
        buf.write(ch);
        escaped = false;
        continue;
      }
      if (ch == r'\') {
        buf.write(ch);
        escaped = true;
        continue;
      }
      if (ch == "'" || ch == '"') {
        if (quote == null) {
          // 进入字符串：单引号统一换成双引号，JSON 只认双引号。
          buf.write('"');
          quote = ch;
          continue;
        }
        if (quote == ch) {
          buf.write('"');
          quote = null;
          continue;
        }
        // 字符串内部出现另一种引号：双引号必须转义，单引号原样保留。
        buf.write(ch == '"' ? r'\"' : "'");
        continue;
      }
      buf.write(ch);
    }
    final decoded = jsonDecode(buf.toString());
    if (decoded is! Map<String, dynamic>) {
      throw const RemoteCatalogException('源站返回的不是 JSON 对象');
    }
    return decoded;
  }

  void dispose() {
    try {
      _client.close(force: true);
    } catch (_) {
      // flutter_test 注入的 HttpClient 不接受带参数的 close。
    }
  }
}
