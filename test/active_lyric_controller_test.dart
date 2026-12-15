import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/active_lyric_controller.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/music_qq.dart';

/// 全局共享歌词控制器：统一查询、繁简、偏移、边界定时器、缓存升级同步。
void main() {
  setUp(clearLyricFallbackCache);

  final lrc = LyricParser.parse(
    '[00:01.00]第一句\n[00:03.00]第二句\n[00:05.00]第三句',
  );

  Future<void> settle(WidgetTester tester) async {
    // 取词链路是异步的：让它把已经排好的 microtask / timer 走完。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
  }

  group('统一查询', () {
    testWidgets('歌名 / 歌手 / 时长 / 网易云 id 一起进 LyricQuery', (tester) async {
      LyricQuery? asked;
      final controller = ActiveLyricController(
        neteaseLoader: (id) async => lrc,
      );
      addTearDown(controller.dispose);

      controller.bindTrack(
        rid: 'wy:42',
        title: '晴天',
        artist: '周杰伦',
        album: '叶惠美',
        duration: const Duration(seconds: 200),
      );
      await settle(tester);

      asked = controller.query;
      expect(asked, isNotNull);
      expect(asked!.title, '晴天');
      expect(asked.artist, '周杰伦');
      expect(asked.album, '叶惠美');
      expect(asked.duration, const Duration(seconds: 200));
      expect(asked.neteaseId, 42);
    });

    testWidgets('多集取单集名；集表时长兜底', (tester) async {
      LyricQuery? asked;
      final controller = ActiveLyricController(
        chain: <LyricFetcher>[
          _Fetcher('capture', lrc, onQuery: (q) => asked = q),
        ],
      );
      addTearDown(controller.dispose);

      controller.bindTrack(
        rid: 'kg:abc123',
        title: '整本书的名字',
        artist: '演播者',
        // 播放器还没拿到真实时长：用集表里的那一条兜底。
        episodeDuration: const Duration(seconds: 183),
        episodeTitle: '第3回 夜行',
        episodeCount: 12,
      );
      await settle(tester);

      expect(asked, isNotNull);
      expect(asked!.title, '第3回 夜行', reason: '多集取单集名，不拿整本书名去搜');
      expect(asked!.duration, const Duration(seconds: 183));
    });

    testWidgets('B 站标题先洗成歌名', (tester) async {
      LyricQuery? asked;
      final controller = ActiveLyricController(
        chain: <LyricFetcher>[
          _Fetcher('capture', lrc, onQuery: (q) => asked = q),
        ],
      );
      addTearDown(controller.dispose);

      controller.bindTrack(
        rid: 'bili:BV1xx:1',
        title: '【4K】《晴天》现场版 MV',
      );
      await settle(tester);

      expect(asked, isNotNull);
      expect(asked!.title, '晴天');
    });

    testWidgets('听书 rid：不构造查询、不联网，落空态', (tester) async {
      var called = 0;
      final controller = ActiveLyricController(
        chain: <LyricFetcher>[
          _Fetcher('boom', null, onQuery: (_) => called++),
        ],
      );
      addTearDown(controller.dispose);

      controller.bindTrack(
        rid: '1888888888',
        title: '斗罗大陆',
        episodeDuration: const Duration(minutes: 20),
      );
      await settle(tester);

      expect(called, 0);
      expect(controller.query, isNull);
      expect(controller.value.loading, isFalse);
      expect(controller.value.isEmpty, isTrue);
      // 「有声书没有词」不是「没连上」。
      expect(controller.value.failed, isFalse);
    });
  });

  group('统一词源 / 繁简 / 偏移', () {
    testWidgets('两个控制器拿到同一份 Lrc、同一个 activeIndex', (tester) async {
      final traditional = LyricParser.parse(
        '[00:01.00]我們的愛\n[00:03.00]第二句',
      );
      ActiveLyricController make() =>
          ActiveLyricController(neteaseLoader: (id) async => traditional);

      final a = make();
      final b = make();
      addTearDown(a.dispose);
      addTearDown(b.dispose);

      a.bindTrack(rid: 'wy:7', title: '测试歌名', duration: const Duration(seconds: 9));
      b.bindTrack(rid: 'wy:7', title: '测试歌名', duration: const Duration(seconds: 9));
      await settle(tester);

      a.setPosition(const Duration(seconds: 2));
      b.setPosition(const Duration(seconds: 2));

      expect(
        identical(a.value.rawLrc, b.value.rawLrc),
        isTrue,
        reason: 'raw 同一份',
      );
      expect(
        identical(a.value.lrc, b.value.lrc),
        isTrue,
        reason: '同一份 Lrc 对象',
      );
      expect(a.value.activeIndex, b.value.activeIndex);
      expect(a.value.queryKey, b.value.queryKey);
      // 默认繁转简。
      expect(a.value.lrc.lines.first.text, '我们的爱');
      expect(a.value.simplified, isTrue);
      expect(a.value.source, 'netease');
      expect(a.value.sourceLabel, '网易云音乐');
    });

    testWidgets('关掉繁简：回到繁体，修订号 +1、当前行不变', (tester) async {
      final traditional = LyricParser.parse('[00:01.00]我們的愛');
      final controller = ActiveLyricController(
        neteaseLoader: (id) async => traditional,
      );
      addTearDown(controller.dispose);

      controller.bindTrack(rid: 'wy:7', title: 'x', duration: const Duration(seconds: 9));
      await settle(tester);
      final revision = controller.value.revision;
      expect(controller.value.lrc.lines.first.text, '我们的爱');

      controller.setSimplified(false);
      expect(controller.value.lrc.lines.first.text, '我們的愛');
      expect(controller.value.revision, revision + 1);
    });

    testWidgets('时间轴偏移套在统一的那一份上', (tester) async {
      final controller = ActiveLyricController(
        neteaseLoader: (id) async => lrc,
      );
      addTearDown(controller.dispose);

      controller.bindTrack(rid: 'wy:7', title: 'x', duration: const Duration(seconds: 9));
      await settle(tester);
      expect(controller.value.lrc.lines.first.at, const Duration(seconds: 1));

      controller.setOffsetMs(2000);
      expect(controller.value.lrc.lines.first.at, const Duration(seconds: 3));
      // 原始歌词不被改写（偏移可以随时撤销）。
      expect(controller.value.rawLrc.lines.first.at, const Duration(seconds: 1));

      controller.setOffsetMs(0);
      expect(controller.value.lrc.lines.first.at, const Duration(seconds: 1));
    });

    testWidgets('内存缓存命中：同步 ready，不闪 loading', (tester) async {
      final q = const LyricQuery(
        title: '晴天',
        artist: '周杰伦',
        duration: Duration(seconds: 200),
        neteaseId: 42,
      );
      rememberDirectLyrics(q, LyricsFound(lrc, 'kugou'));

      final controller = ActiveLyricController(
        neteaseLoader: (id) async => throw StateError('不该联网'),
      );
      addTearDown(controller.dispose);

      controller.bindTrack(
        rid: 'wy:42',
        title: '晴天',
        artist: '周杰伦',
        duration: const Duration(seconds: 200),
      );
      // 还没 pump：命中缓存的那条路是同步的。
      expect(controller.value.loading, isFalse);
      expect(controller.value.lrc.isNotEmpty, isTrue);
      expect(controller.value.sourceLabel, '酷狗音乐');
    });

    testWidgets('QQ 直连：先问 QQ 的歌词口，带译文', (tester) async {
      // 相邻字符串字面量拼接：mid 只是「一个非空的标识」，内容无所谓。
      const qqMid = '001OyHbk' '2MSIi4';
      final qq = LyricParser.parse(
        '[00:01.00]First line\n[00:03.00]Second line',
        translation: '[00:01.00]第一句译文',
      );
      String? capturedMid;
      final rid = qqRid(qqMid, name: '晴天', artist: '周杰伦');
      final controller = ActiveLyricController(
        qqLyricLoader: (m) async {
          capturedMid = m;
          return qq;
        },
        chain: const <LyricFetcher>[],
      );
      addTearDown(controller.dispose);

      controller.bindTrack(
        rid: rid,
        title: '晴天',
        duration: const Duration(seconds: 200),
      );
      await settle(tester);

      expect(capturedMid, qqMid);
      expect(controller.value.source, 'qq');
      expect(controller.value.lrc.lines.first.translation, '第一句译文');
    });
  });

  group('精确边界定时器', () {
    testWidgets('只在播放时按行首时间切行，暂停后不再走', (tester) async {
      final controller = ActiveLyricController(
        neteaseLoader: (id) async => lrc,
      );
      addTearDown(controller.dispose);

      controller.bindTrack(rid: 'wy:7', title: 'x', duration: const Duration(seconds: 9));
      await settle(tester);

      expect(controller.value.activeIndex, -1, reason: '还没到第一句');
      controller.setPosition(Duration.zero);
      expect(controller.value.activeIndex, -1);

      controller.setPlaying(true);
      await tester.pump(const Duration(milliseconds: 1001));
      expect(controller.value.activeIndex, 0, reason: '1 秒进第一句');

      await tester.pump(const Duration(milliseconds: 2000));
      expect(controller.value.activeIndex, 1, reason: '3 秒进第二句');

      controller.setPlaying(false);
      await tester.pump(const Duration(seconds: 10));
      expect(controller.value.activeIndex, 1, reason: '暂停后时钟不许自己走');

      controller.setPlaying(true);
      await tester.pump(const Duration(milliseconds: 2100));
      expect(controller.value.activeIndex, 2, reason: '恢复后从当前位置继续');
      // 收尾：撤掉切行定时器，别把悬挂 timer 留给测试框架。
      controller.setPlaying(false);
    });

    testWidgets('倍速把边界折算成墙钟', (tester) async {
      final controller = ActiveLyricController(
        neteaseLoader: (id) async => lrc,
        speed: 2.0,
      );
      addTearDown(controller.dispose);

      controller.bindTrack(rid: 'wy:7', title: 'x', duration: const Duration(seconds: 9));
      await settle(tester);

      controller.setPosition(Duration.zero);
      controller.setPlaying(true);
      // 2 倍速：1 秒媒体时间 = 0.5 秒墙钟。
      await tester.pump(const Duration(milliseconds: 501));
      expect(controller.value.activeIndex, 0);
      controller.setPlaying(false);
    });

    testWidgets('seek 之后立刻重算当前行并重排定时器', (tester) async {
      final controller = ActiveLyricController(
        neteaseLoader: (id) async => lrc,
      );
      addTearDown(controller.dispose);

      controller.bindTrack(rid: 'wy:7', title: 'x', duration: const Duration(seconds: 9));
      await settle(tester);
      controller.setPlaying(true);
      controller.setPosition(const Duration(seconds: 4));
      expect(controller.value.activeIndex, 1);

      controller.setPosition(const Duration(seconds: 5));
      expect(controller.value.activeIndex, 2);
      controller.setPlaying(false);
    });

    testWidgets('dispose 之后不留悬挂定时器', (tester) async {
      final controller = ActiveLyricController(
        neteaseLoader: (id) async => lrc,
      );
      controller.bindTrack(rid: 'wy:7', title: 'x', duration: const Duration(seconds: 9));
      await settle(tester);
      controller.setPlaying(true);
      controller.setPosition(Duration.zero);
      controller.dispose();
      // 定时器已撤：推进时间不会抛「used after dispose」。
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('缓存升级广播', () {
    testWidgets('行级先上屏，逐字晚到后无感换词', (tester) async {
      final lineLevel = LyricParser.parse('[00:01.00]第一句');
      final worded = LyricParser.parseYrc('[1000,4000](1000,2000,0)逐字第一句');

      final controller = ActiveLyricController(
        chain: <LyricFetcher>[
          _Fetcher('line', lineLevel),
          _Fetcher('words', worded, delay: const Duration(milliseconds: 900)),
        ],
      );
      addTearDown(controller.dispose);

      controller.bindTrack(
        rid: 'kg:xyz',
        title: '一首歌',
        duration: const Duration(seconds: 30),
      );
      // 600ms 的逐字窗口到点：先把行级交上去。
      await tester.pump(const Duration(milliseconds: 650));
      expect(controller.value.lrc.hasWords, isFalse);
      expect(controller.value.source, 'line');

      // 迟到 900ms 的逐字结果会走 _upgradeCache 并广播；控制器收到自己的键后
      // 重读缓存、无感换词。
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.value.lrc.hasWords, isTrue);
      expect(controller.value.source, 'words');
      expect(controller.value.lrc.lines.first.text, '逐字第一句');
    });
  });

  group('分平台官方优先与同步防护', () {
    setUp(clearLyricFallbackCache);

    testWidgets('酷狗曲目优先按 hash 走酷狗官方口，无词才走其他平台兜底', (tester) async {
      String? capturedHash;
      var fallbackCalls = 0;
      final kugouLrc = LyricParser.parseKrc('[1000,2000]<0,500,0>酷狗官方');
      final controller = ActiveLyricController(
        kugouLyricLoader: (hash, _) async {
          capturedHash = hash;
          return kugouLrc;
        },
        chain: <LyricFetcher>[
          _Fetcher('qq', lrc, onQuery: (_) => fallbackCalls++),
        ],
      );
      addTearDown(controller.dispose);

      controller.bindTrack(
        rid: 'kg:deadbeef1234',
        title: '晴天',
        artist: '周杰伦',
        duration: const Duration(seconds: 200),
      );
      await settle(tester);

      expect(capturedHash, 'deadbeef1234');
      expect(fallbackCalls, 0);
      expect(controller.value.source, 'kugou');
      expect(controller.value.lrc.lines.single.text, '酷狗官方');
    });

    testWidgets('酷我曲目优先走酷我官方口，无词时退回兜底链', (tester) async {
      String? capturedId;
      final controller = ActiveLyricController(
        kuwoLyricLoader: (id) async {
          capturedId = id;
          return Lrc.empty;
        },
        chain: <LyricFetcher>[_Fetcher('qq', lrc)],
      );
      addTearDown(controller.dispose);

      controller.bindTrack(
        rid: 'kw:51685512',
        title: '晴天',
        artist: '周杰伦',
        duration: const Duration(seconds: 200),
      );
      await settle(tester);

      expect(capturedId, '51685512');
      expect(controller.value.source, 'qq');
      expect(controller.value.lrc.isNotEmpty, isTrue);
    });

    testWidgets('QQ 官方词不会被时间轴错位的别家逐字词顶掉', (tester) async {
      const qqMid = '001OyHbk2MSIi4';
      final qqOfficial = LyricParser.parse(
        '[00:10.00]第一句\n[00:15.00]第二句\n[00:20.00]第三句',
      );
      final shiftedWorded = LyricParser.parseYrc(
        '[14000,2000](14000,500,0)第一句\n'
        '[19000,2000](19000,500,0)第二句\n'
        '[24000,2000](24000,500,0)第三句',
      );
      final controller = ActiveLyricController(
        qqLyricLoader: (_) async => qqOfficial,
        chain: <LyricFetcher>[_Fetcher('lunabeat', shiftedWorded)],
      );
      addTearDown(controller.dispose);

      controller.bindTrack(
        rid: qqRid(qqMid, name: '晴天', artist: '周杰伦'),
        title: '晴天',
        duration: const Duration(seconds: 200),
      );
      await settle(tester);

      expect(controller.value.source, 'qq');
      expect(controller.value.lrc.hasWords, isFalse);
      expect(
        controller.value.lrc.lines.first.at,
        const Duration(seconds: 10),
        reason: '错位 4 秒的别家逐字词必须被拦截，保留 QQ 官方时间轴',
      );
    });

    testWidgets('咪咕曲目直接命中咪咕官方歌词口，带译文', (tester) async {
      String? capturedRid;
      final miguLrc = LyricParser.parse(
        '[00:01.00]Migu official line\n[00:03.00]Second line',
        translation: '[00:01.00]咪咕官方',
      );
      var fallbackCalls = 0;
      final controller = ActiveLyricController(
        miguLyricLoader: (rid) async {
          capturedRid = rid;
          return miguLrc;
        },
        chain: <LyricFetcher>[
          _Fetcher('qq', lrc, onQuery: (_) => fallbackCalls++),
        ],
      );
      addTearDown(controller.dispose);

      controller.bindTrack(
        rid: 'mg:C1:CP2',
        title: '晴天',
        duration: const Duration(seconds: 200),
      );
      await settle(tester);

      expect(capturedRid, 'mg:C1:CP2');
      expect(fallbackCalls, 0);
      expect(controller.value.source, 'migu');
      expect(controller.value.lrc.lines.first.translation, '咪咕官方');
    });

    testWidgets('咪咕官方口空词或超时后走跨源兜底链', (tester) async {
      for (final loader in <Future<Lrc> Function(String)>[
        (_) async => Lrc.empty,
        (_) async => throw TimeoutException('咪咕没回'),
      ]) {
        // 上一轮已经把 lrc 记住了，踢掉同名缓存才能看到这一轮的兜底链。
        clearLyricFallbackCache();
        var fallbackCalls = 0;
        final controller = ActiveLyricController(
          miguLyricLoader: loader,
          chain: <LyricFetcher>[
            _Fetcher('qq', lrc, onQuery: (_) => fallbackCalls++),
          ],
        );
        addTearDown(controller.dispose);

        controller.bindTrack(
          rid: 'mg:C1:CP2',
          title: '晴天',
          artist: '周杰伦',
          duration: const Duration(seconds: 200),
        );
        await settle(tester);

        expect(fallbackCalls, 1);
        expect(controller.value.source, 'qq');
        expect(controller.value.lrc.isNotEmpty, isTrue);
      }
    });

    testWidgets('本地与自建库音乐 rid 也能走兜底取词，听书 rid 仍被排除',
        (tester) async {
      for (final rid in ['local:song-1', 'sub:song_42']) {
        clearLyricFallbackCache();
        var fallbackCalls = 0;
        final controller = ActiveLyricController(
          chain: <LyricFetcher>[
            _Fetcher('qq', lrc, onQuery: (_) => fallbackCalls++),
          ],
        );
        addTearDown(controller.dispose);

        controller.bindTrack(
          rid: rid,
          title: '晴天',
          artist: '周杰伦',
          duration: const Duration(seconds: 200),
        );
        await settle(tester);

        expect(fallbackCalls, 1, reason: '$rid 是音乐，应该进入兜底链');
        expect(controller.value.source, 'qq');
      }
    });

    testWidgets('缓冲期间冻住切行定时器，行内 seek 立即递增 syncSeq 发布', (tester) async {
      final controller = ActiveLyricController(
        neteaseLoader: (_) async => lrc,
      );
      addTearDown(controller.dispose);

      controller.bindTrack(
        rid: 'wy:99',
        title: '测试',
        duration: const Duration(seconds: 10),
      );
      await settle(tester);

      controller.setPosition(const Duration(milliseconds: 1200));
      controller.setPlaying(true);
      expect(controller.value.activeIndex, 0);

      // 进入缓冲：切行定时器被冻结，过 3 秒也不提前切到第 1 行。
      controller.setBuffering(true);
      expect(controller.value.playing, isFalse);
      await tester.pump(const Duration(seconds: 3));
      expect(controller.value.activeIndex, 0);

      // 缓冲恢复后重新开始走表。
      controller.setBuffering(false);
      expect(controller.value.playing, isTrue);

      // 行内 seek（同在第 0 行 1.0s..3.0s 之间前跳 >600ms）：递增 syncSeq 通知扫光对齐。
      final seqBefore = controller.value.syncSeq;
      controller.setPosition(const Duration(milliseconds: 2200));
      expect(controller.value.activeIndex, 0);
      expect(controller.value.syncSeq, greaterThan(seqBefore));

      // 停播撤掉切行定时器，避免 testWidgets 收尾报 pending timer。
      controller.setPlaying(false);
    });

    testWidgets('无时长起播拿到词后，真实时长落定会自动按真实时长重拉', (tester) async {
      final seenDurations = <Duration?>[];
      final controller = ActiveLyricController(
        chain: <LyricFetcher>[
          _Fetcher(
            'qq',
            lrc,
            onQuery: (q) => seenDurations.add(q.duration),
          ),
        ],
      );
      addTearDown(controller.dispose);

      controller.bindTrack(rid: 'mg:1:2', title: '测试歌', artist: '歌手');
      await settle(tester);
      expect(seenDurations, <Duration?>[null]);

      controller.bindTrack(
        rid: 'mg:1:2',
        title: '测试歌',
        artist: '歌手',
        duration: const Duration(seconds: 210),
      );
      await settle(tester);
      expect(seenDurations, <Duration?>[null, const Duration(seconds: 210)]);
    });
  });
}

class _Fetcher implements LyricFetcher {
  _Fetcher(
    this.name,
    this.lrc, {
    this.delay = Duration.zero,
    this.onQuery,
  });

  @override
  final String name;

  final Lrc? lrc;
  final Duration delay;
  final void Function(LyricQuery query)? onQuery;

  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    onQuery?.call(q);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return lrc;
  }
}
