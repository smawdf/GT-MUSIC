import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;

import 'models.dart';
import 'remote_catalog.dart';

/// 七八听书（www.ting78.com）远程目录：关键词检索 + 整本集表 + 单集直链。
///
/// 这一站和回声/酷我/蜻蜓都不一样：
///   * 播放页 /play/{bookId}-{page}-{ep}.html 的 HTML 里直接写着 xmcdn 的
///     m4a 直链，无签名、无防盗链（不带 Referer 也 200）；
///   * 站内 search.php 被「系统安全验证」图片码挡住，程序化搜索走不通；
///   * 但站方的 xml/rss.xml 是全站书目（实测 21024 条，含书名/播音/详情
///     链接），所以检索改成「本地索引」：随包带一份 21k 条快照
///     （assets/sources/t78_index.tsv，约 760KB），缺失时才联网下 RSS。
///     网络索引也会落盘到 Directory.systemTemp/gt_t78/index.tsv。
///
/// rid 形如 `t78:<bookId>:<page>:<ep>`，前缀是必须的：回声是
/// bookId:movieId、蜻蜓是 q:cid:pid，不隔离就会被别的链路抢走。
class T78Catalog {
  T78Catalog(this._client);

  final HttpClient _client;

  static const host = 'https://www.ting78.com';
  static const ridTag = 't78:';
  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
  static const _timeout = Duration(seconds: 10);

  /// RSS 索引的缓存时长。源站书目变化不快，7 天足够。
  static const _indexTtl = Duration(days: 7);

  static bool accepts(String rid) => rid.startsWith(ridTag);

  /// t78:21033:0:3 -> (21033, 0, 3)。格式不对返回 null。
  static ({String bookId, int page, int ep})? parseRid(String rid) {
    if (!accepts(rid)) return null;
    final parts = rid.substring(ridTag.length).split(':');
    if (parts.length != 3) return null;
    final page = int.tryParse(parts[1]);
    final ep = int.tryParse(parts[2]);
    if (!RegExp(r'^\d+$').hasMatch(parts[0]) || page == null || ep == null) {
      return null;
    }
    return (bookId: parts[0], page: page, ep: ep);
  }

  static String playUrl(String bookId, int page, int ep) =>
      host +
      '/play/' +
      bookId +
      '-' +
      page.toString() +
      '-' +
      ep.toString() +
      '.html';

  static String detailUrl(String bookId) => host + '/mp3/' + bookId + '.html';

  // ── 索引 ────────────────────────────────────────────────────────────────

  static List<T78Entry> _index = const <T78Entry>[];
  static Future<void>? _indexFuture;
  static DateTime? _retryAfter;

  /// 启动时加载随包索引（21k 条，约 760KB）：不联网、不解析 17MB RSS。
  /// 源站书目变动时发新版覆盖 assets/sources/t78_index.tsv 即可。
  static Future<void> loadBundledIndex() async {
    if (_index.isNotEmpty) return;
    try {
      final text = await rootBundle.loadString('assets/sources/t78_index.tsv');
      final rows = _parseIndexTsv(text);
      if (rows.isNotEmpty) _index = rows;
    } catch (_) {
      // 资产缺失时退回网络索引，不拦启动。
    }
  }

  /// 第一次非空搜索时在后台先下一遍书目（约 5.4MB 压缩传输 / 17MB 解压文本）。
  /// 本次搜索先只返回其它源，索引好了下一次搜索才带七八听书。
  static Future<void> warmUp() => _ensureIndex();

  static Future<void> _ensureIndex() {
    final running = _indexFuture;
    if (running != null) {
      final retry = _retryAfter;
      if (retry == null || DateTime.now().isBefore(retry)) return running;
      // 上次失败已过冷却：允许再试一次（不用重启 App）。
      _indexFuture = null;
      _retryAfter = null;
    }
    final f = _loadIndex().catchError((Object _) {
      // 失败后 5 分钟内不再重下，避免每次搜索都拉 17MB；过了窗口自动重试。
      _retryAfter = DateTime.now().add(const Duration(minutes: 5));
    });
    _indexFuture = f;
    return f;
  }

  static Future<void> _loadIndex() async {
    final file = _cacheFile;
    List<T78Entry>? stale;
    try {
      if (await file.exists()) {
        final stat = await file.stat();
        final text = await file.readAsString();
        final rows = _parseIndexTsv(text);
        if (rows.isNotEmpty) {
          if (DateTime.now().difference(stat.modified) < _indexTtl) {
            _index = rows;
            return;
          }
          // 过期但还能用：网络挂了就靠它顶着，别让搜索突然空白。
          stale = rows;
        }
      }
    } catch (_) {
      // 缓存坏了就当没有，下面重新下。
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final rows = await _fetchRssEntries(client);
      if (rows.isEmpty) {
        throw const RemoteCatalogException('七八听书 RSS 里没有书目');
      }
      _index = rows;
      try {
        await file.parent.create(recursive: true);
        await file.writeAsString(_encodeIndexTsv(rows), flush: true);
      } catch (_) {
        // 落盘失败只影响下次冷启动，不影响本次搜索。
      }
    } catch (_) {
      if (stale != null) {
        _index = stale;
        return;
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  static File get _cacheFile =>
      File(Directory.systemTemp.path + '/gt_t78/index.tsv');

  static String _encodeIndexTsv(List<T78Entry> rows) => rows
      .map((e) => e.id + '\t' + _oneLine(e.title) + '\t' + _oneLine(e.author))
      .join('\n');

  static List<T78Entry> _parseIndexTsv(String text) {
    final out = <T78Entry>[];
    for (final line in text.split('\n')) {
      if (line.isEmpty) continue;
      final parts = line.split('\t');
      if (parts.length < 2) continue;
      final id = parts[0].trim();
      final title = parts[1].trim();
      if (id.isEmpty || title.isEmpty) continue;
      // 随包和旧磁盘索引也可能保留源站的 HTML 字符实体。
      out.add(T78Entry(id, title, parts.length > 2 ? _clean(parts[2]) : ''));
    }
    return out;
  }

  /// 流式读 RSS，逐条解析后只保留「id/title/author」三列。
  ///
  /// 不在内存里留 17MB 的整段 XML：每读到一条 </item> 就解析并从缓冲里丢掉，
  /// 低端机不会因为一次全文 split 出现几十 MB 的峰值。
  static Future<List<T78Entry>> _fetchRssEntries(HttpClient client) async {
    final req = await client
        .getUrl(Uri.parse(host + '/xml/rss.xml'))
        .timeout(const Duration(seconds: 10));
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    req.headers.set(HttpHeaders.acceptHeader, 'application/xml,text/xml,*/*');
    req.headers.set(HttpHeaders.refererHeader, host + '/');
    final res = await req.close().timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw RemoteCatalogException('七八听书 RSS 返回 ' + res.statusCode.toString());
    }
    final out = <T78Entry>[];
    final buffer = StringBuffer();
    var inItem = false;
    final lines = res
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(const Duration(seconds: 45));
    await for (final line in lines) {
      if (!inItem) {
        final start = line.indexOf('<item>');
        if (start < 0) continue;
        inItem = true;
        buffer.clear();
        buffer.write(line.substring(start + '<item>'.length));
      } else {
        buffer.write('\n');
        buffer.write(line);
      }
      final text = buffer.toString();
      final end = text.indexOf('</item>');
      if (end < 0) continue;
      final item = text.substring(0, end);
      final entry = _parseItem(item);
      if (entry != null) out.add(entry);
      inItem = false;
      buffer.clear();
    }
    if (out.isEmpty) {
      throw const RemoteCatalogException('七八听书 RSS 里没有书目');
    }
    return out;
  }

  static T78Entry? _parseItem(String item) {
    final title = _clean(
      RegExp(r'<title><!\[CDATA\[([\s\S]*?)\]\]></title>')
              .firstMatch(item)
              ?.group(1) ??
          '',
    );
    final link =
        RegExp(r'<link>\s*([\s\S]*?)\s*</link>').firstMatch(item)?.group(1) ??
        '';
    final author = _clean(
      RegExp(r'<author><!\[CDATA\[([\s\S]*?)\]\]></author>')
              .firstMatch(item)
              ?.group(1) ??
          '',
    );
    final id = RegExp(r'/mp3/(\d+)\.html').firstMatch(link)?.group(1) ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    return T78Entry(id, title, author);
  }

  /// 从 RSS XML 抽出「书名 / 播音 / bookId」。公开只为单测能直接喂样本。
  static List<T78Entry> parseRssItems(String xml) {
    final out = <T78Entry>[];
    for (final block in xml.split('<item>').skip(1)) {
      final item = block.split('</item>').first;
      final entry = _parseItem(item);
      if (entry != null) out.add(entry);
    }
    return out;
  }

  // ── 搜索 ────────────────────────────────────────────────────────────────

  /// 关键词 → 书目。RSS 索引没准备好时先返回空表并后台下载，
  /// 由调度器的其它源先顶着，索引好了下次搜索自然出现。
  Future<List<RemoteBook>> search(
    String keyword, {
    int limit = 12,
    bool enrich = false,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const <RemoteBook>[];
    if (_index.isEmpty) {
      // 索引还没好就先把下载跑起来，本次先返回空表 —— 不在这里挂超时计时器，
      // 否则 flutter_test 的 fake_async 会因为悬着的 Timer 判失败。
      unawaited(_ensureIndex());
      return const <RemoteBook>[];
    }
    final lower = kw.toLowerCase();
    final scored = <({int score, T78Entry entry})>[];
    for (final e in _index) {
      final s = _score(e, lower);
      if (s > 0) scored.add((score: s, entry: e));
    }
    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      return a.entry.title.length.compareTo(b.entry.title.length);
    });
    final seen = <String>{};
    final out = <RemoteBook>[];
    for (final s in scored) {
      final e = s.entry;
      if (!seen.add(e.id)) continue;
      out.add(
        RemoteBook(
          id: e.id,
          title: e.title,
          artist: e.author,
          author: '',
          cover: '',
          desc: '',
          categoryId: '',
          sourceId: RemoteBook.t78,
          episodeCount: 0,
        ),
      );
      if (out.length >= limit) break;
    }
    if (enrich && out.isNotEmpty) {
      // 搜索行要显示「N 回」和封面；RSS 没这两列，只给前几条拉详情补上。
      // 只补主查询词（enrich 由 BookSearchService 只对 head 打开），
      // 拼音扩展词不重复打详情请求。
      final n = out.length < 3 ? out.length : 3;
      final filled = await Future.wait([
        for (var i = 0; i < n; i++) _enrichOne(out[i]),
      ]);
      for (var i = 0; i < n; i++) {
        out[i] = filled[i];
      }
    }
    return out;
  }

  Future<RemoteBook> _enrichOne(RemoteBook b) async {
    try {
      final html = await _getText(_client, detailUrl(b.id));
      final d = parseDetail(html, b.id);
      if (d.episodes.isEmpty) return b;
      return RemoteBook(
        id: b.id,
        title: d.title.isEmpty ? b.title : d.title,
        artist: d.artist.isEmpty ? b.artist : d.artist,
        author: b.author,
        cover: d.cover.isEmpty ? b.cover : d.cover,
        desc: b.desc,
        categoryId: b.categoryId,
        sourceId: b.sourceId,
        episodeCount: d.episodes.length,
        heat: b.heat,
        trackTitle: b.trackTitle,
        trackSeconds: b.trackSeconds,
        publishedAt: b.publishedAt,
        rid: b.rid,
      );
    } catch (_) {
      return b;
    }
  }

  static int _score(T78Entry e, String kw) {
    final title = e.title.toLowerCase();
    final author = e.author.toLowerCase();
    if (title == kw) return 100;
    if (title.startsWith(kw)) return 80;
    if (title.contains(kw)) return 60;
    if (author == kw) return 50;
    if (author.contains(kw)) return 40;
    return 0;
  }

  // ── 集表 ────────────────────────────────────────────────────────────────

  /// 拉整本集表。详情页把全部回目直接铺在一页（实测 770 条），
  /// 每条都是 `<a title="回名" href="/play/{id}-{page}-{ep}.html">`。
  Future<BookAudio> loadBook(RemoteBook book) async {
    final html = await _getText(_client, detailUrl(book.id));
    final detail = parseDetail(html, book.id);
    if (detail.episodes.isEmpty) {
      throw const RemoteCatalogException('七八听书没有可取的回目');
    }
    return BookAudio.fromJson(book.localId, {
      'title': detail.title.isEmpty ? book.title : detail.title,
      'artist': detail.artist.isEmpty ? book.artist : detail.artist,
      'total': detail.episodes.length,
      'cover': detail.cover.isEmpty ? book.cover : detail.cover,
      'episodes': detail.episodes,
    });
  }

  /// 公开只为单测。返回详情页里的标题、播音、封面与集表。
  static ({
    String title,
    String artist,
    String cover,
    List<Map<String, dynamic>> episodes,
  })
  parseDetail(String html, String bookId) {
    final title = _clean(
      RegExp(
            r'<h1[^>]*>([\s\S]*?)</h1>',
            caseSensitive: false,
          ).firstMatch(html)?.group(1) ??
          '',
    );
    final artistByYou =
        RegExp(r'由\s*<a[^>]*>([^<]*)</a>[^<]{0,20}?播音')
            .firstMatch(html)
            ?.group(1) ??
        '';
    final artistByLabel =
        RegExp(r'播音：\s*<a[^>]*>([^<]*)</a>').firstMatch(html)?.group(1) ?? '';
    final artist = _clean(artistByYou).isEmpty
        ? _clean(artistByLabel)
        : _clean(artistByYou);

    var cover = '';
    final byAlt = RegExp(
      '<img[^>]+src="([^"]+)"[^>]*alt="' + RegExp.escape(title) + '"',
      caseSensitive: false,
    ).firstMatch(html);
    final byUpload = RegExp(
      r'<img[^>]+src="(/uploads/[^"]+)"',
      caseSensitive: false,
    ).firstMatch(html);
    final rawCover = byAlt?.group(1) ?? byUpload?.group(1) ?? '';
    if (rawCover.startsWith('//')) {
      cover = 'https:' + rawCover;
    } else if (rawCover.startsWith('/')) {
      cover = host + rawCover;
    } else {
      cover = rawCover;
    }

    final anchorRe = RegExp(
      '<a\\b([^>]*?)href="/play/' +
          RegExp.escape(bookId) +
          '-(\\d+)-(\\d+)\\.html"([^>]*)>([\\s\\S]*?)</a>',
      caseSensitive: false,
    );
    final byKey = <String, Map<String, dynamic>>{};
    for (final m in anchorRe.allMatches(html)) {
      final page = int.tryParse(m.group(2) ?? '');
      final ep = int.tryParse(m.group(3) ?? '');
      if (page == null || ep == null) continue;
      final attrs = (m.group(1) ?? '') + ' ' + (m.group(4) ?? '');
      final titleAttr = RegExp(r'title="([^"]*)"').firstMatch(attrs)?.group(1);
      final text = _clean(
        _stripTags(m.group(5) ?? '').replaceAll('&nbsp;', ' '),
      );
      var name = _clean(titleAttr ?? text);
      if (name.isEmpty || name == '开始收听') name = text;
      if (name == '开始收听') name = '';
      final key = page.toString() + ':' + ep.toString();
      final old = byKey[key];
      if (old == null || (('' + old['name']).isEmpty && name.isNotEmpty)) {
        byKey[key] = {'page': page, 'ep': ep, 'name': name};
      }
    }
    final rows = byKey.values.toList()
      ..sort((a, b) {
        final byPage = (a['page'] as int).compareTo(b['page'] as int);
        if (byPage != 0) return byPage;
        return (a['ep'] as int).compareTo(b['ep'] as int);
      });
    final episodes = <Map<String, dynamic>>[];
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      final page = r['page'] as int;
      final ep = r['ep'] as int;
      episodes.add({
        'index': i + 1,
        'rid': ridTag + bookId + ':' + page.toString() + ':' + ep.toString(),
        'name': r['name'] as String,
        'duration': 0,
      });
    }
    return (title: title, artist: artist, cover: cover, episodes: episodes);
  }

  // ── 单集直链 ────────────────────────────────────────────────────────────

  /// rid → 播放页里那条明文 m4a。播放页本身约 5KB，一次请求就够。
  Future<String> resolveUrl(String rid) async {
    final p = parseRid(rid);
    if (p == null) {
      throw const RemoteCatalogException('七八听书 rid 格式不对');
    }
    final html = await _getText(_client, playUrl(p.bookId, p.page, p.ep));
    final url = mediaUrlOf(html);
    if (url == null) {
      throw const RemoteCatalogException('七八听书播放页没有音频地址');
    }
    return url;
  }

  /// 公开只为单测：从播放页 HTML 抓第一条 m4a/mp3。
  static String? mediaUrlOf(String html) {
    final m = RegExp(
      r'''https?://[^"'\s<>]+\.(?:m4a|mp3|m4s|aac)(?:\?[^"'\s<>]*)?''',
      caseSensitive: false,
    ).firstMatch(html);
    return m?.group(0);
  }

  void dispose() {
    try {
      _client.close(force: true);
    } catch (_) {
      // flutter_test 注入的 HttpClient 不接受带参数的 close。
    }
  }

  // ── 工具 ────────────────────────────────────────────────────────────────

  static Future<String> _getText(
    HttpClient client,
    String url, {
    Duration timeout = _timeout,
  }) async {
    final req = await client.getUrl(Uri.parse(url)).timeout(timeout);
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    req.headers.set(HttpHeaders.acceptHeader, 'text/html,application/xml,*/*');
    req.headers.set(HttpHeaders.refererHeader, host + '/');
    final res = await req.close().timeout(timeout);
    final body = await res.transform(utf8.decoder).join().timeout(timeout);
    if (res.statusCode != 200) {
      throw RemoteCatalogException('七八听书返回 ' + res.statusCode.toString());
    }
    return body;
  }

  static String _stripTags(String s) => s.replaceAll(RegExp(r'<[^>]+>'), ' ');

  static String _clean(String s) {
    var out = s
        .replaceAll('&amp;', '&')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAllMapped(
          RegExp(r'&#(x[0-9a-f]+|[0-9]+);', caseSensitive: false),
          (match) {
            final value = match[1]!;
            final hex = value[0].toLowerCase() == 'x';
            final code = int.tryParse(
              hex ? value.substring(1) : value,
              radix: hex ? 16 : 10,
            );
            if (code == null ||
                code <= 0 ||
                code > 0x10FFFF ||
                (code >= 0xD800 && code <= 0xDFFF)) {
              return match[0]!;
            }
            return String.fromCharCode(code);
          },
        );
    out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
    return out;
  }

  static String _oneLine(String s) =>
      s.replaceAll('\t', ' ').replaceAll('\r', ' ').replaceAll('\n', ' ');
}

class T78Entry {
  const T78Entry(this.id, this.title, this.author);
  final String id;
  final String title;
  final String author;
}
