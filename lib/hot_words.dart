import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'music_search_rows.dart';

/// 联网热词：搜索页空态那排胶囊的文字从哪来。
///
/// 之前是写死的八个歌手名，跟当天各平台在推什么完全无关。这里按源站各自取一份
/// 真榜单，键与 [MusicSearchSource.id] 对齐（'wy' / 'qq' / 'kw' / 'kg' / 'mg'），
/// B 站另给一个 'bili'。
///
/// 五家里 **酷我没有**：kw 的 searchKey 要 csrf token（LX-N 那边也是注释掉的），
/// 所以 'kw' 不出现在结果里，界面对着它回落成综合榜。
///
/// 设计取向：
/// - 一家一请求、各自 try、八秒上限：任何一家挂掉只损失自己那一份，不连坐；
/// - 拿到的整份落 SharedPreferences（[prefsKey]），冷启动先用上次的，见面即用；
/// - 半小时内不重复打网络（[ttl]），重进搜索页不会连打五个请求。
///
/// 接口（2026-11-04 本机 curl 实测全部 200）：
/// - 网易云 GET  http://music.163.com/api/search/chart/detail?id=HOT_SEARCH_SONG%23%40%23
///        回 {code:200, data:{itemList:[{searchWord:…}]}}；备用 /api/search/hot?type=1111
/// - QQ    POST https://u.y.qq.com/cgi-bin/musicu.fcg  模块 GetHotkeyForQQMusicPC
///        回 {code:0, hotkey:{data:{vec_hotkey:[{query:…}]}}}
/// - 酷狗  GET  http://gateway.kugou.com/api/v3/search/hot_tab?signature=…&appid=1005…
///        回 {errcode:0, data:{list:[{keywords:[{keyword:…}]}]}}
/// - 咪咕  GET  http://jadeite.migu.cn:7090/music_search/v3/search/hotword
///        回 {code:"000000", data:{hotwords:[{hotwordList:[{word:…}]}]}}
/// - B 站  GET  https://s.search.bilibili.com/main/hotword
///        回 {code:0, list:[{keyword:…}]}
class HotWords {
  /// [loader] 只给测试注入；默认走真实五家。
  HotWords({Future<Map<String, List<String>>> Function()? loader})
    : _loader = loader ?? _fetchAll;

  final Future<Map<String, List<String>>> Function() _loader;

  /// 落盘键。带版本号：格式将来变了就换键，不去猜旧数据。
  static const String prefsKey = 'search.hotWords.v1';

  /// 多久算过期。短到能跟上当天热点，长到不至于每次进页都打五个请求。
  static const Duration ttl = Duration(minutes: 30);

  Map<String, List<String>> _memo = const <String, List<String>>{};
  bool _memoFresh = false;
  Future<Map<String, List<String>>>? _inFlight;

  /// 当前手里那份（可能来自上一次会话的磁盘缓存）。
  Map<String, List<String>> get memo => _memo;

  /// 只看缓存，不发网络。进页第一帧用它 —— 有就立刻摆真的，别先摆假词。
  Future<Map<String, List<String>>> peek() async {
    if (_memoFresh) return _memo;
    final saved = await _readDisk();
    if (saved.isNotEmpty) {
      _memo = saved;
      _memoFresh = true;
    }
    return _memo;
  }

  /// 拿一份可用的：内存未过期直接用；否则打网络（同一时刻只允许一次）。
  Future<Map<String, List<String>>> ensure({bool force = false}) {
    if (!force && _memoFresh) return Future.value(_memo);
    final running = _inFlight;
    if (running != null) return running;
    final future = _run(force: force);
    _inFlight = future;
    return future;
  }

  Future<Map<String, List<String>>> _run({required bool force}) async {
    try {
      final fresh = await _loader();
      if (fresh.isNotEmpty) {
        _memo = fresh;
        _memoFresh = true;
        unawaited(_writeDisk(fresh));
        return fresh;
      }
    } catch (_) {
      // 网络整体挂掉：把旧的那份继续用，空手也不抛给界面。
    } finally {
      _inFlight = null;
    }
    if (force) return _memo;
    return peek();
  }

  Future<Map<String, List<String>>> _readDisk() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return const <String, List<String>>{};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const <String, List<String>>{};
      final at = decoded['at'];
      if (at is! int) return const <String, List<String>>{};
      if (DateTime.now().millisecondsSinceEpoch - at > ttl.inMilliseconds) {
        return const <String, List<String>>{};
      }
      final lists = decoded['lists'];
      if (lists is! Map) return const <String, List<String>>{};
      final out = <String, List<String>>{};
      for (final entry in lists.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || value is! List) continue;
        final words = <String>[
          for (final item in value)
            if (item is String && item.trim().isNotEmpty) item.trim(),
        ];
        if (words.isNotEmpty) out[key] = words;
      }
      return out;
    } catch (_) {
      return const <String, List<String>>{};
    }
  }

  Future<void> _writeDisk(Map<String, List<String>> lists) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefsKey,
        jsonEncode(<String, Object>{
          'at': DateTime.now().millisecondsSinceEpoch,
          'lists': lists,
        }),
      );
    } catch (_) {
      // 存不下就只留内存那份，不影响这一次显示。
    }
  }

  /// B 站那一路的键。它的热搜是**视频热榜**（体育、电竞、时事），不是歌名，
  /// 所以只在该源被选中时单独摆，绝不参与「综合热门」的合并 —— 否则音乐搜索页
  /// 里会冒出「C罗宣布从葡萄牙国家队退役」这种词条。
  static const String biliKey = 'bili';

  /// 音乐源那几家的键（顺序即合并时的轮转顺序）。
  static const List<String> musicKeys = <String>['wy', 'qq', 'kg', 'kw', 'mg'];

  /// 只合音乐源。B 站与任何未列名的新源都不参与。
  static List<String> mergeMusic(
    Map<String, List<String>> bySource, {
    int max = 12,
  }) => merge(<List<String>>[
    for (final key in musicKeys)
      if (bySource[key] != null) bySource[key]!,
  ], max: max);

  /// 把几家的词轮转交错成一条：直接首尾拼接会变成「先全网易、再全 QQ」，
  /// 用户看到的前八个全来自一家；轮转后每家都露脸。
  static List<String> merge(Iterable<List<String>> lists, {int max = 12}) {
    final queues = <List<String>>[
      for (final list in lists)
        if (list.isNotEmpty) List<String>.of(list),
    ];
    final out = <String>[];
    final seen = <String>{};
    var index = 0;
    while (out.length < max && queues.isNotEmpty) {
      final position = index % queues.length;
      final queue = queues[position];
      final take = queue.isEmpty ? null : queue.removeAt(0);
      if (take == null) {
        queues.removeAt(position);
        if (queues.isEmpty) break;
        continue;
      }
      final key = take.toLowerCase().replaceAll(RegExp(r'\s+'), '');
      if (key.isEmpty || !seen.add(key)) {
        index++;
        continue;
      }
      // 「我不难过李荣浩」这类把歌名和歌手黏在一起的词条丢掉，
      // 保留先出现的干净短词；长词必须含短词且短词不架空长词语义。
      if (key.length >= 6 &&
          out.any(
            (String kept) =>
                kept.length >= 3 &&
                key.contains(kept.toLowerCase().replaceAll(RegExp(r'\s+'), '')),
          )) {
        index++;
        continue;
      }
      out.add(take);
      index++;
    }
    return out;
  }

  // ---- 网络 ----

  static const String _ua =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/120.0.0.0 Mobile Safari/537.36';

  static final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6);

  static Future<Map<String, List<String>>> _fetchAll() async {
    final tasks = <String, Future<List<String>>>{
      'wy': _netease(),
      'qq': _qq(),
      'kg': _kugou(),
      'kw': _kuwo(),
      'mg': _migu(),
      'bili': _bili(),
    };
    final out = <String, List<String>>{};
    await Future.wait<void>(<Future<void>>[
      for (final entry in tasks.entries)
        () async {
          try {
            final words = await entry.value.timeout(const Duration(seconds: 8));
            if (words.isNotEmpty) out[entry.key] = words;
          } catch (_) {
            // 一家失败只丢这家。
          }
        }(),
    ]);
    return out;
  }

  static Future<Map<String, dynamic>> _json(
    String method,
    String url, {
    Map<String, String> headers = const <String, String>{},
    Object? body,
  }) async {
    final request = await _client.openUrl(method, Uri.parse(url));
    request.headers.set(HttpHeaders.userAgentHeader, _ua);
    for (final entry in headers.entries) {
      request.headers.set(entry.key, entry.value);
    }
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode} $url');
    }
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw FormatException('not an object: $url');
    }
    return decoded;
  }

  /// 酷我热搜：`hotword.kuwo.cn/hotword.s?...&tabid=1`（LX `kw/hotSearch.js`
  /// 同一条），`status == 'ok'` 时取 `tagvalue[].key`。
  static Future<List<String>> _kuwo() async {
    final body = await _json(
      'GET',
      'http://hotword.kuwo.cn/hotword.s?prod=kwplayer_ar_10.7.6.1'
          '&corp=kuwo&newver=2&vipver=10.7.6.1'
          '&source=kwplayer_ar_10.7.6.1_40.apk&p2p=1&notrace=0&uid=0'
          '&plat=kwplayer_ar&rformat=json&encoding=utf8&tabid=1',
      headers: const <String, String>{
        'User-Agent': 'Dalvik/2.1.0 (Linux; U; Android 9;)',
      },
    );
    if ('${body['status']}'.toLowerCase() != 'ok') return const <String>[];
    return _pick(body['tagvalue'], 'key', max: 20);
  }

  static Future<List<String>> _netease() async {
    const headers = <String, String>{'Referer': 'http://music.163.com/'};
    try {
      final body = await _json(
        'GET',
        'http://music.163.com/api/search/chart/detail'
            '?id=HOT_SEARCH_SONG%23%40%23',
        headers: headers,
      );
      final data = body['data'];
      final list = data is Map ? data['itemList'] : null;
      final words = _pick(list, 'searchWord');
      if (words.isNotEmpty) return words;
    } catch (_) {
      // 落到备用口子。
    }
    final body = await _json(
      'GET',
      'https://music.163.com/api/search/hot?type=1111',
      headers: headers,
    );
    final result = body['result'];
    final hots = result is Map ? result['hots'] : null;
    return _pick(hots, 'first');
  }

  static Future<List<String>> _qq() async {
    final body = await _json(
      'POST',
      'https://u.y.qq.com/cgi-bin/musicu.fcg',
      headers: const <String, String>{
        'Referer': 'https://y.qq.com/portal/player.html',
      },
      body: <String, Object>{
        'comm': <String, Object>{
          'ct': '19',
          'cv': '1803',
          'guid': '0',
          'patch': '118',
          'tmeAppID': 'qqmusic',
          'tmeLoginType': 0,
          'uin': '0',
          'wid': '0',
        },
        'hotkey': <String, Object>{
          'method': 'GetHotkeyForQQMusicPC',
          'module': 'tencent_musicsoso_hotkey.HotkeyService',
          'param': <String, Object>{'search_id': '', 'uin': 0},
        },
      },
    );
    final hotkey = body['hotkey'];
    final data = hotkey is Map ? hotkey['data'] : null;
    final vec = data is Map ? data['vec_hotkey'] : null;
    return _pick(vec, 'query', fallbackKey: 'k');
  }

  static Future<List<String>> _kugou() async {
    final body = await _json(
      'GET',
      'http://gateway.kugou.com/api/v3/search/hot_tab'
          '?signature=ee44edb9d7155821412d220bcaf509dd'
          '&appid=1005&clientver=10026&plat=0',
      headers: const <String, String>{
        'dfid': '1ssiv93oVqMp27cirf2CvoF1',
        'mid': '156798703528610303473757548878786007104',
        'clienttime': '1584257267',
        'x-router': 'msearch.kugou.com',
        'user-agent':
            'Android9-AndroidPhone-10020-130-0-searchrecommendprotocol-wifi',
        'kg-rc': '1',
      },
    );
    final data = body['data'];
    final list = data is Map ? data['list'] : null;
    final words = <String>[];
    if (list is List) {
      for (final tab in list) {
        if (tab is! Map) continue;
        final keywords = tab['keywords'];
        if (keywords is! List) continue;
        for (final item in keywords) {
          if (item is! Map) continue;
          final word = item['keyword'];
          if (word is String && word.trim().isNotEmpty) {
            words.add(_unescape(word.trim()));
          }
        }
      }
    }
    return _dedupe(words, max: 12);
  }

  static Future<List<String>> _migu() async {
    final body = await _json(
      'GET',
      'http://jadeite.migu.cn:7090/music_search/v3/search/hotword',
    );
    final data = body['data'];
    final groups = data is Map ? data['hotwords'] : null;
    final words = <String>[];
    if (groups is List) {
      for (final group in groups) {
        if (group is! Map) continue;
        final list = group['hotwordList'];
        if (list is! List) continue;
        for (final item in list) {
          if (item is! Map) continue;
          final word = item['word'];
          if (word is String && word.trim().isNotEmpty) {
            final text = _unescape(word.trim());
            // 咪咕的热词表混着彩铃订购的推广位（「彩铃随身听 PSY.P」），
            // 那不是可搜的词条，点进去只会得到一堆铃声业务页。
            if (text.contains('彩铃')) continue;
            words.add(text);
          }
        }
      }
    }
    return _dedupe(words, max: 10);
  }

  static Future<List<String>> _bili() async {
    final body = await _json(
      'GET',
      'https://s.search.bilibili.com/main/hotword',
      headers: const <String, String>{'Referer': 'https://www.bilibili.com/'},
    );
    return _pick(body['list'], 'keyword', max: 10);
  }

  static List<String> _pick(
    Object? list,
    String key, {
    String? fallbackKey,
    int max = 20,
  }) {
    final words = <String>[];
    if (list is List) {
      for (final item in list) {
        if (item is! Map) continue;
        final value =
            item[key] ?? (fallbackKey == null ? null : item[fallbackKey]);
        if (value is String && value.trim().isNotEmpty) {
          words.add(_unescape(value.trim()));
        }
      }
    }
    return _dedupe(words, max: max);
  }

  static List<String> _dedupe(List<String> words, {required int max}) {
    final out = <String>[];
    final seen = <String>{};
    for (final word in words) {
      final key = word.toLowerCase().replaceAll(RegExp(r'\s+'), '');
      if (key.isEmpty || !seen.add(key)) continue;
      out.add(word);
      if (out.length >= max) break;
    }
    return out;
  }

  /// 酷狗/咪咕回的是 HTML 转义过的（&amp; 之类），直接摆进胶囊就是乱码。
  static String _unescape(String text) {
    if (!text.contains('&')) return text;
    return text
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ');
  }
}
