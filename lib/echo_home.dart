import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'remote_catalog.dart';

/// 回声首页（m.mekui.com）一次吐全的真实结构。
///
/// 源站没有「热门词」接口（`/api/search/hot` 404），也没有「按栏目列书」接口
/// （`/api/list/ecms` 404，`/api/search/ecms?classid=` 会被忽略），但它首页的
/// Next.js flight 数据里把整页内容一次发下来：
///
///   · `cats` —— 12 个顶级栏目（classid / classname / classpath / sonclass）
///   · `swiperList` `stickyList` `friendList` `hotList` `commentList`
///     `todayList` `latestFinishedList` `newtList` —— 八个内容区块，每条书目
///     的字段和 [RemoteBook.fromJson] 完全兼容
///
/// 首页「热门检索」的词表就取自 [categoryNames]（源站自己的栏目名），不再是
/// 源码里手挑的常量 —— 源站加一个栏目，这里自动多一个词。
class EchoHome {
  const EchoHome._({required this.cats, required this.books});

  /// 源站栏目树，按源站返回顺序（classid 升序）。
  final List<EchoCat> cats;

  /// 首页八个区块的书目合集，按区块顺序、按 id 去重。
  final List<RemoteBook> books;

  static const _base = 'https://m.mekui.com';

  static const _ua =
      'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static const _timeout = Duration(seconds: 8);

  /// 源站栏目名，顺序即源站的栏目顺序。
  List<String> get categoryNames => [for (final c in cats) c.name];

  /// 栏目树，格式与 `EchoCategories.tops` 相同，可直接喂给
  /// `EchoCategories.install`。
  Map<String, ({String name, List<int> children})> get tree => {
    for (final c in cats) c.classid: (name: c.name, children: c.children),
  };

  /// 拉首页并解析。拿不到（断网、改版、超时）一律回 null，由调用方降级。
  static Future<EchoHome?> load([HttpClient? client]) async {
    final own = client == null;
    final http = client ?? HttpClient();
    try {
      final req = await http.getUrl(Uri.parse('$_base/')).timeout(_timeout);
      req.headers
        ..set(HttpHeaders.userAgentHeader, _ua)
        ..set(HttpHeaders.acceptHeader, 'text/html,*/*');
      final resp = await req.close().timeout(_timeout);
      if (resp.statusCode != HttpStatus.ok) return null;
      final html = await utf8.decodeStream(resp).timeout(_timeout);
      return parse(html);
    } catch (_) {
      return null;
    } finally {
      if (own) {
        try {
          http.close(force: true);
        } catch (_) {
          // 测试里注入的 _MockHttpClient 不接受带参数的 close。
        }
      }
    }
  }

  /// 从首页 HTML 里把 flight 数据抠出来解析 —— 纯函数，方便单测。
  ///
  /// 数据在 HTML 里是塞进 JS 字符串的，引号写成 `\"`；先整体去一层转义，
  /// 再从 `initialData` 之后第一个 `{` 起做括号配对，才能拿到合法 JSON。
  static EchoHome? parse(String html) {
    if (html.isEmpty) return null;
    final flat = html.replaceAll(r'\"', '"');
    var from = 0;
    while (true) {
      final at = flat.indexOf('initialData', from);
      if (at < 0) return null;
      from = at + 1;
      final start = flat.indexOf('{', at);
      if (start < 0) return null;
      final end = _matchBrace(flat, start);
      if (end < 0) continue;
      Object? decoded;
      try {
        decoded = jsonDecode(flat.substring(start, end + 1));
      } catch (_) {
        continue;
      }
      if (decoded is! Map) continue;
      final home = fromInitialData(decoded.cast<String, dynamic>());
      if (home != null) return home;
    }
  }

  /// 把 `initialData` 那层对象变成 [EchoHome]。字段缺失就是缺，不猜。
  static EchoHome? fromInitialData(Map<String, dynamic> data) {
    final cats = <EchoCat>[];
    final rawCats = data['cats'];
    if (rawCats is List) {
      for (final row in rawCats.whereType<Map>()) {
        final cat = EchoCat.fromJson(row.cast<String, dynamic>());
        if (cat != null) cats.add(cat);
      }
    }
    final books = <RemoteBook>[];
    final seen = <String>{};
    for (final key in _blockKeys) {
      final block = data[key];
      if (block is! List) continue;
      for (final row in block.whereType<Map>()) {
        final rb = RemoteBook.fromJson(row.cast<String, dynamic>());
        if (rb.id.isEmpty || rb.title.isEmpty) continue;
        if (!seen.add(rb.id)) continue;
        books.add(rb);
      }
    }
    if (cats.isEmpty && books.isEmpty) return null;
    return EchoHome._(cats: cats, books: books);
  }

  /// initialData 里放书目的区块，顺序即首页从上到下的顺序。
  static const _blockKeys = [
    'swiperList',
    'stickyList',
    'friendList',
    'hotList',
    'commentList',
    'todayList',
    'latestFinishedList',
    'newtList',
  ];

  /// 从 [start] 处的 `{` 找到配对的 `}`。字符串里的括号与转义引号不算数。
  static int _matchBrace(String s, int start) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < s.length; i++) {
      final ch = s[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return -1;
  }
}

/// 源站的一个栏目：`classid` 顶级号 + `classname` 原名 + `sonclass` 子栏目号。
class EchoCat {
  const EchoCat({
    required this.classid,
    required this.name,
    required this.path,
    required this.children,
  });

  /// 顶级栏目的 classid 字符串（如 '30'），原样保留源站的值。
  final String classid;

  /// 栏目原名（如「评书」）。
  final String name;

  /// 栏目路径（`classpath` 字段，如 `pingshu`），没有就是空串。
  final String path;

  /// 直属子栏目号（源站 `sonclass` 的 `1|2|5` 管道串，已拆成 int）。
  final List<int> children;

  /// 解析一条 cats 记录；缺 `classname` 的行没有意义，回 null。
  static EchoCat? fromJson(Map<String, dynamic> j) {
    final name = '${j['classname'] ?? ''}'.trim();
    if (name.isEmpty) return null;
    final rawId = '${j['classid'] ?? ''}'.trim();
    if (rawId.isEmpty) return null;
    final children = <int>[];
    final rawSon = '${j['sonclass'] ?? ''}';
    for (final part in rawSon.split('|')) {
      final id = int.tryParse(part.trim());
      if (id != null) children.add(id);
    }
    return EchoCat(
      classid: rawId,
      name: name,
      path: '${j['classpath'] ?? ''}'.trim(),
      children: children,
    );
  }
}
