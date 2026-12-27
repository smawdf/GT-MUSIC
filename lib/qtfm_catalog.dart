import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';
import 'remote_catalog.dart';

/// 蜻蜓 FM（webapi.qtfm.cn）远程目录：搜索 + 整本集表 + 单集直链。
///
/// 三个接口全匿名、无签名、无登录（2026-10 在本机网络逐条实测，Python 侧
/// 对应 tools/qtfm.py）：
///
///   GET /api/mobile/search/keyword/{kw}
///       -> channels.data[]（专辑：id/title/cover/program_count/playcount/podcasters）
///          programs.data[]（单集，多是播客，不进听书区）
///   GET /api/mobile/player/channels/{cid}/pages/{n}
///       -> pageIndex / pageSize(30) / total / programs[{programId,title,duration}]
///   GET /api/mobile/channels/{cid}/programs/{pid}
///       -> programInfo.audioUrl，302 落到 vohwod-sign.qtfm.cn/*.m4a
///
/// 翻页只认 pages/{n}：programs/{pid} 里的 pid 是「锚定集」，返回的永远是
/// 包含它的那一页，拿它翻页只会原地打转（实测 pagesize / pageIndex / page
/// 三个参数全被忽略，始终 pageIndex=1）。
///
/// rid 用 `q:<channelId>:<programId>`。带 q: 前缀是因为回声的 rid 是
/// bookId:movieId，两者都含冒号 —— 不加前缀会被回声的 accepts 抢走。
class QtfmCatalog {
  QtfmCatalog(this._client);

  final HttpClient _client;

  static const base = 'https://webapi.qtfm.cn';

  /// rid 前缀，同时也是 RemoteBook.localId 的前缀来源。
  static const ridTag = 'q:';

  /// 一页 30 条是源站写死的，翻页只能按这个粒度走。
  static const pageSize = 30;

  /// 单本书集数上限（防源站抽风把 800 集当 8 万页翻）。
  static const maxEpisodes = 5000;

  static const _timeout = Duration(seconds: 8);

  static const _ua =
      'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static bool accepts(String rid) => rid.startsWith(ridTag);

  /// q:456275:23667361 -> (456275, 23667361)。格式不对返回 null。
  static ({String cid, String pid})? parseRid(String rid) {
    if (!accepts(rid)) return null;
    final parts = rid.substring(ridTag.length).split(':');
    if (parts.length != 2) return null;
    final cid = parts[0];
    final pid = parts[1];
    if (cid.isEmpty || pid.isEmpty) return null;
    return (cid: cid, pid: pid);
  }

  /// 关键词搜专辑。抛出的异常由调用方降级成「只显示其它源」。
  Future<List<RemoteBook>> search(String keyword, {int limit = 12}) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final map = await _getJson(
      '$base/api/mobile/search/keyword/${Uri.encodeComponent(kw)}',
    );
    final channels = map['channels'];
    if (channels is! Map) return const [];
    final rows = channels['data'];
    if (rows is! List) return const [];
    final out = <RemoteBook>[];
    for (final raw in rows) {
      if (raw is! Map) continue;
      final j = raw.cast<String, dynamic>();
      final id = '${j['id'] ?? ''}'.trim();
      final title = '${j['title'] ?? ''}'.trim();
      if (id.isEmpty || title.isEmpty) continue;
      out.add(
        RemoteBook(
          id: id,
          title: title,
          // 实测搜索接口给的是单数 podcaster（字符串），专辑接口给的是
          // podcasters（数组）。两个都试，免得换个接口演播者就空了。
          artist: artistLabel(j['podcasters'] ?? j['podcaster']),
          author: '',
          cover: '${j['cover'] ?? ''}'.trim(),
          desc: '${j['description'] ?? ''}'.trim(),
          categoryId: '',
          sourceId: RemoteBook.qtfm,
          episodeCount: (j['program_count'] as num?)?.toInt() ?? 0,
          heat: parseHeat('${j['playcount'] ?? ''}'),
        ),
      );
      if (out.length >= limit) break;
    }
    return out;
  }

  /// 拉整本集表。rid 直接把 cid 与 programId 拼成 q:cid:pid。
  Future<BookAudio> loadBook(RemoteBook book) async {
    final cid = book.id;
    final episodes = <Map<String, dynamic>>[];
    var page = 1;
    var total = 0;
    while (true) {
      final map = await _getJson(
        '$base/api/mobile/player/channels/$cid/pages/$page',
      );
      total = (map['total'] as num?)?.toInt() ?? total;
      final rows = map['programs'];
      if (rows is! List || rows.isEmpty) break;
      for (final raw in rows) {
        if (raw is! Map) continue;
        final j = raw.cast<String, dynamic>();
        final pid = '${j['programId'] ?? ''}'.trim();
        if (pid.isEmpty) continue;
        episodes.add({
          'index': episodes.length + 1,
          'rid': '$ridTag$cid:$pid',
          'name': '${j['title'] ?? ''}'.trim(),
          'duration': (j['duration'] as num?)?.toInt() ?? 0,
        });
      }
      if (episodes.length >= maxEpisodes) break;
      if (total > 0 && episodes.length >= total) break;
      page++;
      if (page > 200) break;
    }
    if (episodes.isEmpty) {
      throw const RemoteCatalogException('蜻蜓没有可取的回目');
    }
    return BookAudio.fromJson(book.localId, {
      'title': book.title,
      'artist': book.artist,
      'total': episodes.length,
      'cover': book.cover,
      'episodes': episodes,
    });
  }

  /// 单集直链。返回的地址自带签名，会 302 到 m4a；有效期十几分钟，
  /// 所以只走 SourceRouter 的短缓存，不落盘。
  ///
  /// 解析不出来就抛：调度器靠异常记录这条链路的失败并换下一条，返回空串会被
  /// 当成「成功但地址是空的」，反而污染权重。
  Future<String> resolveUrl(String rid) async {
    final parts = parseRid(rid);
    if (parts == null) {
      throw const RemoteCatalogException('蜻蜓 rid 格式不对');
    }
    final map = await _getJson(
      '$base/api/mobile/channels/${parts.cid}/programs/${parts.pid}',
    );
    final info = map['programInfo'];
    if (info is! Map) {
      throw const RemoteCatalogException('蜻蜓这一回没有节目详情');
    }
    final url = '${info['audioUrl'] ?? ''}'.trim();
    if (!url.startsWith('http')) {
      throw const RemoteCatalogException('蜻蜓没有给出播放地址');
    }
    return url;
  }

  /// 演播者字段实测有三种形态：单数 `podcaster`（纯字符串，搜索接口用这个）、
  /// 复数 `podcasters`（[{name:..}] / [{podcasterName:..}]，专辑接口用这个）。
  /// 全都收，取第一个非空；取不到就空串（界面上就不显示演播者，不编）。
  /// 公开只为了单测能直接验这两种形态，不给外部用。
  static String artistLabel(Object? raw) {
    if (raw is String) return raw.trim();
    if (raw is! List) return '';
    for (final it in raw) {
      if (it is String && it.trim().isNotEmpty) return it.trim();
      if (it is Map) {
        for (final key in const [
          'name',
          'podcasterName',
          'nickname',
          'title',
        ]) {
          final v = '${it[key] ?? ''}'.trim();
          if (v.isNotEmpty) return v;
        }
      }
    }
    return '';
  }

  /// 源站热度是「1208.8万」「4.4亿」「3968」这种人读的字符串，转成整数才好排序。
  /// 取不到按 0 —— 排到有热度的后面，不编数。
  static int parseHeat(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return 0;
    final m = RegExp(r'^([0-9.]+)\s*([万亿]?)$').firstMatch(s);
    if (m == null) return 0;
    final n = double.tryParse(m.group(1)!);
    if (n == null) return 0;
    return switch (m.group(2)) {
      '万' => (n * 10000).round(),
      '亿' => (n * 100000000).round(),
      _ => n.round(),
    };
  }

  Future<Map<String, dynamic>> _getJson(String path) async {
    final req = await _client.getUrl(Uri.parse(path)).timeout(_timeout);
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json,*/*');
    req.headers.set(HttpHeaders.refererHeader, 'https://m.qtfm.cn/');
    final res = await req.close().timeout(_timeout);
    final body = await res.transform(utf8.decoder).join().timeout(_timeout);
    if (res.statusCode != 200) {
      throw RemoteCatalogException('蜻蜓返回 ${res.statusCode}');
    }
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw const RemoteCatalogException('蜻蜓返回的不是 JSON 对象');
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
