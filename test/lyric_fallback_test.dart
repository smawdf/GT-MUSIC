import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';

/// 假歌本站：同一台机器上同时扮 lrclib（/api/get、/api/search）与酷狗
/// （/search、/download），两边路径不冲突，所以一个 server 就够。
class _FakeServer {
  _FakeServer(this._server) {
    _server.listen(_handle);
  }

  final HttpServer _server;
  String get base => 'http://127.0.0.1:${_server.port}';

  /// 打进来的请求路径，按顺序记下来 —— 用来断言「到底问了谁、问了几次」。
  final List<String> hits = <String>[];

  // ---- lrclib ----
  bool lrclibExactOk = true;
  bool lrclibInstrumental = false;
  String lrclibSynced = '[00:01.00]first line\n[00:05.00]second line';
  String lrclibPlain = '';
  double lrclibDuration = 200;

  // ---- 酷狗 ----
  bool kugouHasCandidate = true;
  double kugouDurationMs = 200000;
  String kugouProductFrom = '官方推荐歌词';
  String kugouLrc = '[00:02.00]酷狗第一句\n[00:06.00]酷狗第二句';

  Future<void> close() => _server.close(force: true);

  Map<String, Object?> _lrclibItem() => <String, Object?>{
    'trackName': 'Blank Space',
    'duration': lrclibDuration,
    'instrumental': lrclibInstrumental,
    'syncedLyrics': lrclibSynced,
    'plainLyrics': lrclibPlain,
  };

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    hits.add(path);
    req.response.headers.contentType = ContentType.json;
    if (path == '/api/get') {
      if (!lrclibExactOk) {
        req.response.statusCode = HttpStatus.notFound;
        req.response.write('{}');
        await req.response.close();
        return;
      }
      req.response.write(jsonEncode(_lrclibItem()));
    } else if (path == '/api/search') {
      req.response.write(jsonEncode(<Object?>[_lrclibItem()]));
    } else if (path == '/search') {
      final list = <Object?>[
        if (kugouHasCandidate)
          <String, Object?>{
            'id': 1645318,
            'accesskey': 'ABCDEF',
            'duration': kugouDurationMs,
            'product_from': kugouProductFrom,
          },
      ];
      req.response.write(jsonEncode(<String, Object?>{'candidates': list}));
    } else if (path == '/download') {
      req.response.write(
        jsonEncode(<String, Object?>{
          'content': base64.encode(utf8.encode(kugouLrc)),
        }),
      );
    } else {
      req.response.statusCode = HttpStatus.notFound;
      req.response.write('{}');
    }
    await req.response.close();
  }
}

/// 一家永远连不上的站：抛异常 = 这次没连上（不是「没收录」）。
class _BoomFetcher implements LyricFetcher {
  _BoomFetcher({required this.name});

  @override
  final String name;

  int calls = 0;

  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    calls += 1;
    throw const SocketException('boom');
  }
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    // flutter_test 默认把 HttpClient 换成「一律 400」的假货，而本文件要打本地假源站。
    HttpOverrides.global = null;
  });

  late _FakeServer server;
  late LrclibFetcher lrclib;
  late KugouFetcher kugou;

  setUp(() async {
    clearLyricFallbackCache();
    server = _FakeServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    final base = Uri.parse(server.base);
    lrclib = LrclibFetcher(base: base, timeout: const Duration(seconds: 5));
    kugou = KugouFetcher(base: base, timeout: const Duration(seconds: 5));
  });

  tearDown(() async {
    await server.close();
  });

  const query = LyricQuery(
    title: 'Blank Space',
    artist: 'Taylor Swift',
    duration: Duration(seconds: 200),
  );

  test('网易云有词就不去别人家问', () async {
    var asked = 0;
    final found = await findLyrics(
      const LyricQuery(
        title: 'Blank Space',
        artist: 'Taylor Swift',
        duration: Duration(seconds: 200),
        neteaseId: 1901371647,
      ),
      chain: <LyricFetcher>[kugou, lrclib],
      netease: (id) async {
        asked += 1;
        return LyricParser.parse('[00:01.00]网易云给的词');
      },
    );
    expect(asked, 1);
    expect(found.source, 'netease');
    expect(found.isEmpty, isFalse);
    expect(server.hits, isEmpty);
  });

  test('中文歌先问 QQ 与酷狗、拉丁先问 lrclib', () {
    final cjk = defaultLyricChain(const LyricQuery(title: '晴天'));
    final latin = defaultLyricChain(const LyricQuery(title: 'Blank Space'));
    expect(cjk.map((f) => f.name).toList(), <String>[
      'qq',
      'kugou',
      'lunabeat',
      'lrclib',
    ]);
    expect(latin.map((f) => f.name).toList(), <String>[
      'lrclib',
      'qq',
      'kugou',
      'lunabeat',
    ]);
  });

  test('酷狗的词是 base64 明文 LRC，解出来直接能用', () async {
    final lrc = await kugou.fetch(const LyricQuery(title: '晴天', artist: '周杰伦'));
    expect(lrc, isNotNull);
    expect(lrc!.lines.map((l) => l.text).toList(), <String>['酷狗第一句', '酷狗第二句']);
    // 先试 KRC（假站点返回的不是 krc1，会失败），再退回明文 LRC —— 两次 /download。
    expect(server.hits, <String>['/search', '/download', '/download']);
  });

  test('时长对不上的候选一律剔除', () async {
    server.kugouDurationMs = 400000; // 差 200 秒，明显是另一版
    expect(await kugou.fetch(query), isNull);
    server.kugouDurationMs = 202000; // 差 2 秒，同一版
    expect(await kugou.fetch(query), isNotNull);
  });

  test('纯音乐占位跳过，无时间轴的 plainLyrics 也不收', () async {
    server.lrclibInstrumental = true;
    expect(await lrclib.fetch(query), isNull);
    server.lrclibInstrumental = false;
    server.lrclibSynced = '';
    server.lrclibPlain = 'only plain text, no timestamps';
    expect(await lrclib.fetch(query), isNull);
  });

  test('lrclib 精确查 404 就退到搜索', () async {
    server.lrclibExactOk = false;
    final lrc = await lrclib.fetch(query);
    expect(lrc, isNotNull);
    expect(server.hits, <String>['/api/get', '/api/search']);
  });

  test('一家都没连上：failed 为真，界面才敢说「没取到」', () async {
    final boom = _BoomFetcher(name: 'boom');
    final found = await findLyrics(query, chain: <LyricFetcher>[boom]);
    expect(found.isEmpty, isTrue);
    expect(found.failed, isTrue);
    expect(found.source, isEmpty);
    expect(boom.calls, 1);
  });

  test('都没收录：failed 为假，界面说「暂无歌词」', () async {
    server.kugouHasCandidate = false;
    server.lrclibExactOk = false;
    server.lrclibSynced = '';
    final found = await findLyrics(query, chain: <LyricFetcher>[kugou, lrclib]);
    expect(found.isEmpty, isTrue);
    expect(found.failed, isFalse);
  });

  test('同一首歌第二次进歌词页不再打网络', () async {
    await findLyrics(query, chain: <LyricFetcher>[kugou]);
    final first = server.hits.length;
    expect(first, greaterThan(0));
    final again = await findLyrics(query, chain: <LyricFetcher>[kugou]);
    expect(again.source, 'kugou');
    expect(server.hits.length, first);
  });

  test('没歌名就不去别人家空串撞运气', () async {
    final boom = _BoomFetcher(name: 'boom');
    final found = await findLyrics(
      const LyricQuery(title: '  '),
      chain: <LyricFetcher>[boom],
    );
    expect(boom.calls, 0);
    expect(server.hits, isEmpty);
    expect(found.isEmpty, isTrue);
    expect(found.failed, isFalse);
  });

  test('歌词行带时间轴，界面才排得出高亮', () async {
    final lrc = await lrclib.fetch(query);
    expect(lrc!.lines.first.at, const Duration(seconds: 1));
    expect(lrc.lines.last.at, const Duration(seconds: 5));
  });

  test('抬头与版权行不算歌词：0 秒那几行不留在时间轴上', () async {
    server.lrclibSynced =
        '[00:00.00]Blank Space - Taylor Swift\n'
        '[00:00.00]词: A/B/C/D/E\n'
        '[00:00.50]TME享有本翻译作品的著作权\n'
        '[00:12.00]first line\n'
        '[00:40.00]Blank Space';
    final found = await findLyrics(query, chain: <LyricFetcher>[lrclib]);
    expect(found.lrc.lines.map((l) => l.text).toList(), [
      'first line',
      'Blank Space',
    ]);
    // 第一句之前（还没唱）不该有「当前行」——一开歌词页就扫光在跑，正是
    // 「没唱就动、时间和歌词对不上」（YG 2026-11-23）。
    expect(found.lrc.indexAt(const Duration(seconds: 5)), -1);
    expect(found.lrc.indexAt(const Duration(seconds: 13)), 0);
  });

  test('副歌里等于歌名的那句不误杀（它不在 0 秒）', () async {
    server.lrclibSynced =
        '[00:00.00]Blank Space - Taylor Swift\n'
        '[00:10.00]first line\n'
        '[00:20.00]Blank Space';
    final found = await findLyrics(query, chain: <LyricFetcher>[lrclib]);
    expect(found.lrc.lines.map((l) => l.text).toList(), [
      'first line',
      'Blank Space',
    ]);
  });

  test('抬头 + 版权译文都不上屏（不走解析层的旧缓存也过滤）', () async {
    // 真机实拍（GiiiRIP / BIGBANG）：文件第一行是「歌名 - 歌手」，它下面挂的
    // 「译文」正是 TME 那句版权声明，两行都在 0 秒。它们成了「当前行」，
    // 于是没开口扫光就在跑、时间也对不上（YG 2026-11-23）。
    final raw = Lrc.fromLines(<LyricLine>[
      const LyricLine(
        at: Duration.zero,
        text: 'GiiiRIP - BIGBANG (빅뱅)',
        translation: 'TME享有本翻译作品的著作权',
      ),
      const LyricLine(at: Duration.zero, text: '词: G-DRAGON/TEDDY'),
      const LyricLine(at: Duration(seconds: 12), text: '너와 나나나'),
    ]);
    final found = await findLyrics(
      const LyricQuery(
        title: 'GiiiRIP',
        // 歌手的括号后缀可能和文件里不一致 —— 抬头判定按「同时含歌名与歌手」认。
        artist: 'BIGBANG',
        duration: Duration(seconds: 164),
      ),
      chain: <LyricFetcher>[_StaticFetcher(raw)],
    );
    expect(found.lrc.lines.map((l) => l.text).toList(), ['너와 나나나']);
    expect(found.lrc.lines.single.translation, isNull);
    expect(found.lrc.indexAt(const Duration(seconds: 5)), -1);
  });

  test('stripLyricMeta：QQ 直连那份也掐得干净（它不走 findLyrics 出口）', () {
    final raw = Lrc.fromLines(<LyricLine>[
      const LyricLine(
        at: Duration.zero,
        text: 'GiiiRIP - BIGBANG (빅뱅)',
        translation: 'TME享有本翻译作品的著作权',
      ),
      const LyricLine(at: Duration(seconds: 12), text: '너와 나나나'),
    ]);
    final out = stripLyricMeta(
      raw,
      const LyricQuery(title: 'GiiiRIP', artist: 'BIGBANG (빅뱅)'),
    );
    expect(out.lines.map((l) => l.text).toList(), ['너와 나나나']);
  });

  test('stripLyricMeta：顿号写法的多人歌手，抬头也掐得掉', () {
    // 实测（2026-11-23）：酷狗《万里长城永不倒 (Live)》的第一行是
    // 「万里长城永不倒 (Live) - 香港中乐团/叶振棠 (Johnny Ip)」，而我们手里的
    // 歌手写的是「香港中乐团、叶振棠」。顿号不归一，两串歌手永远对不上，
    // 0 秒那一行就留在轴上 —— 一进歌词页，还没开唱就先亮着一行「歌名 - 歌手」。
    final raw = Lrc.fromLines(<LyricLine>[
      const LyricLine(
        at: Duration.zero,
        text: '万里长城永不倒 (Live) - 香港中乐团/叶振棠 (Johnny Ip)',
      ),
      const LyricLine(at: Duration(milliseconds: 17160), text: '昏睡百年国人渐已醒'),
    ]);
    final out = stripLyricMeta(
      raw,
      const LyricQuery(title: '万里长城永不倒 (Live)', artist: '香港中乐团、叶振棠'),
    );
    expect(out.lines.map((l) => l.text).toList(), <String>['昏睡百年国人渐已醒']);
  });

  test('stripLyricMeta：抬头只写其中一位歌手也认', () {
    final raw = Lrc.fromLines(<LyricLine>[
      const LyricLine(at: Duration.zero, text: '晴天 - 周杰伦'),
      const LyricLine(at: Duration(seconds: 12), text: '故事的小黄花'),
    ]);
    final out = stripLyricMeta(
      raw,
      const LyricQuery(title: '晴天', artist: '周杰伦、杨瑞代'),
    );
    expect(out.lines.map((l) => l.text).toList(), <String>['故事的小黄花']);
  });

  group('时间轴和这一版音频对不上就不摆', () {
    Lrc at(String stamp) => LyricParser.parse('[$stamp]一句');

    test('正常收尾放行：收尾早几十秒、目录时长差几秒都算同一版', () {
      const audio = Duration(minutes: 3, seconds: 40); // 220s
      expect(lyricFitsDuration(at('03:30.00'), audio), isTrue, reason: '收尾早 10s');
      expect(lyricFitsDuration(at('03:42.00'), audio), isTrue, reason: '目录时长误差');
      expect(lyricFitsDuration(at('03:45.00'), audio), isTrue, reason: '恰好在 +5s 上');
    });

    test('词多出一整段：末句晚于音频结束 5s 以上就丢弃', () {
      const audio = Duration(minutes: 2, seconds: 10); // 130s
      expect(lyricFitsDuration(at('04:30.00'), audio), isFalse);
    });

    test('词比音频短不动它：长尾奏的曲子词就是早早收尾', () {
      const audio = Duration(minutes: 4, seconds: 10); // 250s
      expect(lyricFitsDuration(at('02:00.00'), audio), isTrue, reason: '短一分半也放行');
      expect(lyricFitsDuration(at('00:12.00'), audio), isTrue, reason: '只有几句词也放行');
    });

    test('时长未知 / 空词一律放行：没有判据就不做判断', () {
      expect(lyricFitsDuration(at('04:30.00'), null), isTrue);
      expect(lyricFitsDuration(Lrc.empty, const Duration(minutes: 3)), isTrue);
      expect(lyricFitsDuration(at('04:30.00'), Duration.zero), isTrue);
    });

    test('findLyrics 把对不上的那份当没收录（lunabeat / QQ 直连这条漏网的路）', () async {
      final long = LyricParser.parse('[04:30.00]多出来的一段');
      final found = await findLyrics(
        const LyricQuery(
          title: 'Fake Song Mismatch',
          artist: 'Fake Artist',
          duration: Duration(seconds: 130),
        ),
        chain: <LyricFetcher>[_StaticFetcher(long)],
      );
      expect(found.isEmpty, isTrue);
      expect(found.failed, isFalse, reason: '是「没收录」，不是「没连上」');
    });

    test('对得上就照常给', () async {
      final ok = LyricParser.parse('[00:10.00]第一句\n[02:00.00]最后一句');
      final found = await findLyrics(
        const LyricQuery(
          title: 'Fake Song Fit',
          artist: 'Fake Artist',
          duration: Duration(seconds: 130),
        ),
        chain: <LyricFetcher>[_StaticFetcher(ok)],
      );
      expect(found.isEmpty, isFalse);
      expect(found.source, 'static');
    });
  });

  group('hasCjk：歌名与歌手一起看', () {
    test('英文歌名 + 华语歌手也算中文歌', () {
      // 港台歌手常出英文名的歌（「Hello」是周杰伦的），只查 title 会把这类
      // 判成拉丁歌，先问 lrclib —— 结果就是「中文歌唱十几秒还没词」。
      expect(const LyricQuery(title: 'Hello', artist: '周杰伦').hasCjk, isTrue);
      expect(
        const LyricQuery(title: 'Hello', artist: 'Adele').hasCjk,
        isFalse,
      );
      expect(const LyricQuery(title: '晴天').hasCjk, isTrue);
    });

    test('中文歌先问国内官方源（QQ），拉丁歌先问 lrclib', () {
      final cjk = defaultLyricChain(
        const LyricQuery(title: 'Hello', artist: '周杰伦'),
      );
      expect(cjk.first.name, 'qq');
      final latin = defaultLyricChain(
        const LyricQuery(title: 'Hello', artist: 'Adele'),
      );
      expect(latin.first.name, 'lrclib');
    });
  });

  group('缓存升级广播', () {
    test('行级先返回、逐字晚到：升级内存缓存并广播缓存键', () async {
      const q = LyricQuery(
        title: 'Upgrade Song',
        artist: 'Fake',
        duration: Duration(seconds: 30),
      );
      final lineLevel = LyricParser.parse('[00:01.00]行级一句');
      final worded = LyricParser.parseYrc('[1000,4000](1000,2000,0)逐字一句');

      final events = <String>[];
      final sub = lyricCacheUpgrades.listen(events.add);
      addTearDown(sub.cancel);

      final found = await findLyrics(
        q,
        chain: <LyricFetcher>[
          _StaticFetcher(lineLevel),
          _DelayedFetcher(worded, const Duration(milliseconds: 120)),
        ],
        upgradeWindow: const Duration(milliseconds: 40),
      );
      expect(found.lrc.hasWords, isFalse, reason: '先把行级交出去，不让用户干等');

      // 等迟到的那份逐字结果落进缓存。
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(events, <String>[q.key], reason: '升级必须广播，界面才能无感换词');
      final upgraded = peekCachedLyrics(q);
      expect(upgraded, isNotNull);
      expect(upgraded!.lrc.hasWords, isTrue);
    });
  });
}

/// 直接交一份现成时间轴的假源：模拟「缓存里已经是解析后的对象」那条路。
class _StaticFetcher implements LyricFetcher {
  _StaticFetcher(this.lrc);

  final Lrc lrc;

  @override
  String get name => 'static';

  @override
  Future<Lrc?> fetch(LyricQuery q) async => lrc;
}

/// 迟到的逐字源：先让行级上屏，再在 [delay] 后交出逐字结果。
class _DelayedFetcher implements LyricFetcher {
  _DelayedFetcher(this.lrc, this.delay);

  final Lrc lrc;
  final Duration delay;

  @override
  String get name => 'delayed';

  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    await Future<void>.delayed(delay);
    return lrc;
  }
}
