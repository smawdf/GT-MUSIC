import 'dart:async';

import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/core/lyric_style.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/ui/lyrics_view.dart';
import 'package:gt_listen/ui/toast.dart';

/// 歌词视图：取词、切歌重取、当前行高亮、听书不联网落空态。
void main() {
  // 取词结果有进程内缓存；测试之间必须互相清干净，否则上一个用例的词会漏到下一个。
  setUp(clearLyricFallbackCache);

  final lrc = LyricParser.parse('[00:01.00]第一句\n[00:10.00]第二句');

  Widget host({
    String rid = 'wy:1',
    Duration position = const Duration(seconds: 11),
    bool playing = false,
    Future<Lrc> Function(int id)? loader,
    VoidCallback? onTap,
    double lyricScale = 1.0,
    LyricAlign lyricAlign = LyricAlign.center,
    LyricFont lyricFont = LyricFont.system,
    double? controlsTop,
  }) {
    return MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: SizedBox(
            width: 308,
            height: 308,
            child: LyricsPane(
              rid: rid,
              position: position,
              tracking: 0.7,
              onTap: onTap ?? () {},
              loader: loader ?? (id) async => lrc,
              playing: playing,
              lyricScale: lyricScale,
              lyricAlign: lyricAlign,
              lyricFont: lyricFont,
              controlsTop: controlsTop,
            ),
          ),
        ),
      ),
    );
  }

  /// 字号是从 AnimatedDefaultTextStyle 继承下来的，Text.style 本身是 null，
  /// 要读渲染出来的段落样式才是用户眼里的那一档。
  double? sizeOf(WidgetTester tester, String text) => tester
      .renderObject<RenderParagraph>(find.text(text))
      .text
      .style
      ?.fontSize;

  /// 逐字上色是把每个字放进自己的 TextSpan（颜色各不相同），所以要递归把
  /// 有文字的 span 的颜色按顺序抠出来 —— 只看最外层是拿不到信息的。
  List<Color?> colorsOf(WidgetTester tester, String text) {
    final rp = tester.renderObject<RenderParagraph>(find.text(text));
    final out = <Color?>[];
    void walk(InlineSpan span) {
      if (span is! TextSpan) return;
      if ((span.text ?? '').isNotEmpty) out.add(span.style?.color);
      for (final c in span.children ?? const <InlineSpan>[]) {
        walk(c);
      }
    }

    walk(rp.text);
    return out;
  }

  double alphaOf(WidgetTester tester, String text) =>
      colorsOf(tester, text).first!.a;

  testWidgets('取到歌词就摆出来：所有行同一档字号，层次交给缩放与透明度', (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    expect(find.text('第一句'), findsOneWidget);
    expect(find.text('第二句'), findsOneWidget);
    // 11 秒落在第二句（10s 起）上
    expect(sizeOf(tester, '第二句'), 28);
    // 统一基准字号：非当前行不再缩到 20sp —— 一改字号长句就重新折行、
    // 行高就变，换一句抖一下（Issue #2）。
    expect(sizeOf(tester, '第一句'), 28);
    expect(alphaOf(tester, '第二句'), 1.0);
    expect(alphaOf(tester, '第一句'), closeTo(0.44, 0.01));
  });

  /// 族名要从渲染出来的段落样式读：Text 自己的 style 是 null，族名挂在
  /// 上层的 DefaultTextStyle 上，只有 RenderParagraph 拿到的是解析后的那份。
  String? familyOf(WidgetTester tester, String text) => tester
      .renderObject<RenderParagraph>(find.text(text))
      .text
      .style
      ?.fontFamily;

  TextAlign? alignOf(WidgetTester tester, String text) =>
      tester.renderObject<RenderParagraph>(find.text(text)).textAlign;

  testWidgets('字号系数放大到 1.3 档：所有行统一 28→36.4', (tester) async {
    await tester.pumpWidget(host(lyricScale: 1.3));
    await tester.pumpAndSettle();
    expect(sizeOf(tester, '第二句'), closeTo(28 * 1.3, 0.01));
    expect(sizeOf(tester, '第一句'), closeTo(28 * 1.3, 0.01));
  });

  testWidgets('对齐可切：默认居中，选靠左后整行从左缘起排', (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(alignOf(tester, '第一句'), TextAlign.center);

    await tester.pumpWidget(host(lyricAlign: LyricAlign.left));
    await tester.pumpAndSettle();
    expect(alignOf(tester, '第一句'), TextAlign.left);
    expect(alignOf(tester, '第二句'), TextAlign.left);
  });

  testWidgets('字体可切：衬线走 serif 族，默认档仍用 App 自带字体', (tester) async {
    await tester.pumpWidget(host(lyricFont: LyricFont.serif));
    await tester.pumpAndSettle();
    expect(familyOf(tester, '第二句'), 'serif');

    await tester.pumpWidget(host(lyricFont: LyricFont.mono));
    await tester.pumpAndSettle();
    expect(familyOf(tester, '第二句'), 'monospace');

    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(familyOf(tester, '第二句'), isNot('serif'));
  });

  testWidgets('进度推进后高亮换行', (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(alphaOf(tester, '第二句'), 1.0);

    await tester.pumpWidget(host(position: const Duration(seconds: 2)));
    await tester.pumpAndSettle();

    expect(alphaOf(tester, '第一句'), 1.0, reason: '2 秒落在第一句');
    expect(alphaOf(tester, '第二句'), closeTo(0.44, 0.01));
    // 字号全程不变：换行不重排。
    expect(sizeOf(tester, '第一句'), sizeOf(tester, '第二句'));
  });

  testWidgets('换歌重新取词，新歌不再是上一首的时间轴', (tester) async {
    final asked = <int>[];
    Future<Lrc> loader(int id) async {
      asked.add(id);
      return Lrc.empty;
    }

    await tester.pumpWidget(host(loader: loader));
    await tester.pumpAndSettle();
    expect(asked, [1]);

    await tester.pumpWidget(host(rid: 'wy:2', loader: loader));
    await tester.pumpAndSettle();
    expect(asked, [1, 2]);
  });

  testWidgets('译文跟在行下面，并且也算进这一行的高度', (tester) async {
    final withTrans = LyricParser.parse(
      '[00:01.00]First line\n[00:10.00]Second line',
      translation: '[00:10.00]第二句的译文',
    );
    await tester.pumpWidget(host(loader: (id) async => withTrans));
    await tester.pumpAndSettle();

    expect(find.text('第二句的译文'), findsOneWidget);
    // 译文如果没算进行高，溢出部分会被 ClipRect 裁掉，字在但看不见。
    final para = tester.renderObject<RenderParagraph>(find.text('第二句的译文'));
    expect(para.size.height, greaterThan(0));
    expect(para.textAlign, TextAlign.center);
  });

  testWidgets('听书 rid 不联网，直接空态', (tester) async {
    var asked = 0;
    await tester.pumpWidget(
      host(
        rid: '1888888888',
        loader: (id) async {
          asked++;
          return lrc;
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(asked, 0);
    expect(find.text('暂无歌词'), findsOneWidget);
  });

  testWidgets('取词失败说人话，不冒充「没有歌词」', (tester) async {
    await tester.pumpWidget(
      host(loader: (id) async => throw Exception('offline')),
    );
    await tester.pumpAndSettle();

    expect(find.text('歌词没取到'), findsOneWidget);
    expect(find.text('暂无歌词'), findsNothing);
  });

  testWidgets('同一首第二次进歌词页：内存命中直接 ready，一帧等待文案都不闪', (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(find.text('第一句'), findsOneWidget);

    // 卸载再挂载同一首 —— 点「歌词」时舞台若被重建，走的就是这条路。
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(host());
    await tester.pump(); // 只走一帧：命中内存的话这时已经是 ready
    expect(find.text('正在取歌词…'), findsNothing);
    expect(find.text('第一句'), findsOneWidget);
  });

  testWidgets('真在等网络：先空着，超过 150ms 才摆「正在取歌词…」', (tester) async {
    final pending = Completer<Lrc>();
    await tester.pumpWidget(host(loader: (id) => pending.future));
    await tester.pump();
    // 前 150ms 一个字都不摆：读盘命中的那一次加载本来就在这一窗里结束。
    expect(find.text('正在取歌词…'), findsNothing);

    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('正在取歌词…'), findsOneWidget);

    pending.complete(lrc);
    await tester.pumpAndSettle();
    expect(find.text('第一句'), findsOneWidget);
    expect(find.text('正在取歌词…'), findsNothing);
  });

  testWidgets('离当前行越远越淡：只靠模糊远行会糊成一块灰砖', (tester) async {
    final five = LyricParser.parse(
      '[00:01.00]甲\n[00:05.00]乙\n[00:10.00]丙\n[00:15.00]丁\n[00:20.00]戊',
    );
    await tester.pumpWidget(
      host(loader: (id) async => five, position: const Duration(seconds: 10)),
    );
    await tester.pumpAndSettle();

    expect(alphaOf(tester, '乙'), closeTo(0.44, 0.01), reason: '紧邻的那一行');
    expect(alphaOf(tester, '甲'), closeTo(0.34, 0.01), reason: '隔一行');
    expect(alphaOf(tester, '甲'), lessThan(alphaOf(tester, '乙')));
  });

  testWidgets('有逐字数据时当前行按字扫亮：已唱的点亮、没唱的还暗着', (tester) async {
    final worded = LyricParser.parseYrc('[1000,6000](1000,6000,0)你好世界');
    await tester.pumpWidget(
      host(
        loader: (id) async => worded,
        position: const Duration(milliseconds: 2000),
      ),
    );
    await tester.pumpAndSettle();

    // 当前行还是 28 号大字，只是颜色逐字不同
    expect(sizeOf(tester, '你好世界'), 28);
    final colors = colorsOf(tester, '你好世界');
    expect(colors.length, 4);
    // 第一个字正在唱：比未唱的亮，但还没到实白
    expect(colors[0]!.a, greaterThan(0.42));
    expect(colors[0]!.a, lessThan(1.0));
    // 后三个字还没唱到：统一压暗
    for (final c in colors.skip(1)) {
      expect(c!.a, closeTo(0.42, 0.001));
    }
  });

  testWidgets('没有逐字数据也按字扫亮：整行 LRC 按语速估出扫光时长', (tester) async {
    // 第二句 3 个字 → 3*220+200 = 860ms 的估算扫光，夹在 700ms 下限与
    // 「到下一句还有 4s」之间。刚进这一行时第一个字刚开始亮、最后一个字还暗着。
    //
    // 这一条现在必须开着 playing 手动按帧推进：展示时钟自己转，pumpAndSettle()
    // 永远等不到静止（那是这次改造的代价，也是它该有的样子）。
    await tester.pumpWidget(
      host(position: const Duration(milliseconds: 10000), playing: true),
    );
    await tester.pump(); // 取词的 Future 落定
    await tester.pump(const Duration(milliseconds: 40)); // 时钟走一小步

    final colors = colorsOf(tester, '第二句');
    expect(colors.length, 3, reason: '三个字各占一个 span，才谈得上逐字');
    expect(
      colors[0]!.a,
      greaterThan(0.42),
      reason: '扫光从行首第一个字开始',
    );
    expect(colors[0]!.a, lessThan(1.0), reason: '刚进这一行，第一个字还没唱完');
    expect(colors[2]!.a, closeTo(0.42, 0.001), reason: '最后一个字还没轮到');

    // 0.9s 后三个字全部点亮：估算时长用完就整行实白，不会慢慢拖到下一句。
    await tester.pump(const Duration(milliseconds: 900));
    for (final c in colorsOf(tester, '第二句')) {
      expect(c!.a, closeTo(1.0, 0.001));
    }
  });

  testWidgets('长句不再截断：折几行都整段摆出来', (tester) async {
    const long = '这是一句特别特别长的歌词它以前会在第二行末尾被省略号吃掉所以永远读不全';
    final many = LyricParser.parse('[00:01.00]$long\n[00:30.00]短句');
    await tester.pumpWidget(
      host(loader: (id) async => many, position: const Duration(seconds: 31)),
    );
    await tester.pumpAndSettle();

    final w = tester.widget<Text>(find.text(long));
    expect(w.maxLines, isNull, reason: '放开行数，长句才不会被省略号截掉');
    expect(w.overflow, isNull);
    final para = tester.renderObject<RenderParagraph>(find.text(long));
    expect(para.text.style?.fontSize, 28, reason: '统一基准字号（与是不是当前行无关）');
    expect(
      para.size.height,
      greaterThan(28 * 1.34 * 2),
      reason: '超过两行也该整段摆出来，高度必须跟着行数长',
    );
  });

  testWidgets('这一句唱完就整行实白，不留半亮', (tester) async {
    final worded = LyricParser.parseYrc('[1000,6000](1000,6000,0)你好世界');
    await tester.pumpWidget(
      host(
        loader: (id) async => worded,
        position: const Duration(milliseconds: 7000),
      ),
    );
    await tester.pumpAndSettle();

    for (final c in colorsOf(tester, '你好世界')) {
      expect(c!.a, 1.0);
    }
  });

  testWidgets('轻点面板回调出去（回到封面视图）', (tester) async {
    var taps = 0;
    await tester.pumpWidget(host(onTap: () => taps++));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(LyricsPane));
    expect(taps, 1);
  });

  test('MeiloX constants', () {
    expect(AmLayout.lyricMainSize, 28);
    expect(AmLayout.lyricOtherSize, 20);
    expect(AmLayout.lyricTransSize, 18);
    // AppleMusicPlayer.kt:554-555 实际传入 AppleMusicDimensions.lyricTopFade (100dp)
    // 与 lyricBottomFade (0dp)。此前误抄 LyricScreen.kt:121-122 的默认形参 20 / 100。
    expect(AmLayout.lyricTopFade, 100);
    expect(AmLayout.lyricBottomFade, 0);
    expect(AmLayout.lyricKeepAliveZone, 100);
  });

  group('歌词渐隐对齐 MeiloX AppleMusicPlayer', () {
    test('默认渐变：顶部 100dp 渐隐（透明→纯白），底部无渐隐保持纯白', () {
      const h = 308.0;
      final g = AmLayout.lyricFadeGradient(height: h);
      expect(g, isNotNull);
      expect(g!.begin, Alignment.topCenter);
      expect(g.end, Alignment.bottomCenter);
      expect(g.stops, [0.0, closeTo(100.0 / h, 0.0001), 1.0]);
      expect(g.colors, const [
        Color(0x00FFFFFF),
        Color(0xFFFFFFFF),
        Color(0xFFFFFFFF),
      ]);
    });

    test('全屏视口：topStop 随高度自适应，但始终无底部淡出', () {
      const h = 720.0;
      final g = AmLayout.lyricFadeGradient(height: h);
      expect(g, isNotNull);
      expect(g!.stops, [0.0, closeTo(100.0 / 720.0, 0.0001), 1.0]);
      expect(g.colors.last, const Color(0xFFFFFFFF));
    });

    test('显式传入双向渐隐时兼容四段 stops 且尾部透明', () {
      const h = 300.0;
      final g = AmLayout.lyricFadeGradient(
        height: h,
        topFade: 30,
        bottomFade: 60,
      );
      expect(g, isNotNull);
      expect(g!.stops, [0.0, closeTo(0.1, 0.0001), closeTo(0.8, 0.0001), 1.0]);
      expect(g.colors, const [
        Color(0x00FFFFFF),
        Color(0xFFFFFFFF),
        Color(0xFFFFFFFF),
        Color(0x00FFFFFF),
      ]);
    });

    test('两侧淡出均为 0 或高度非法时返回 null，避免无意义的 ShaderMask 层', () {
      expect(
        AmLayout.lyricFadeGradient(height: 300, topFade: 0, bottomFade: 0),
        isNull,
      );
      expect(AmLayout.lyricFadeGradient(height: 0), isNull);
      expect(AmLayout.lyricFadeGradient(height: -10), isNull);
    });

    testWidgets('就绪态默认挂载 ShaderMask', (tester) async {
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      expect(find.byType(ShaderMask), findsOneWidget);
    });

    testWidgets('当 topFade 与 bottomFade 均置 0 时不套 ShaderMask', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 308,
                height: 308,
                child: LyricsPane(
                  rid: 'wy:1',
                  position: const Duration(seconds: 11),
                  tracking: 0.7,
                  topFade: 0,
                  bottomFade: 0,
                  onTap: () {},
                  loader: (id) async => lrc,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ShaderMask), findsNothing);
    });

    test('LyricsPane 默认参数保留 20/100 兼容听书；音乐模式显式传入 AmLayout 100/0', () {
      final paneDefault = LyricsPane(
        rid: 'wy:1',
        position: Duration.zero,
        tracking: 0.7,
        onTap: () {},
      );
      expect(paneDefault.topFade, 20);
      expect(paneDefault.bottomFade, 100);

      final paneMusic = LyricsPane(
        rid: 'wy:1',
        position: Duration.zero,
        tracking: 0.7,
        topFade: AmLayout.lyricTopFade,
        bottomFade: AmLayout.lyricBottomFade,
        onTap: () {},
      );
      expect(paneMusic.topFade, 100);
      expect(paneMusic.bottomFade, 0);
    });
  });

  testWidgets('non-netease music fallback', (tester) async {
    final fetcher = _TestFetcher('mock', lrc);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LyricsPane(
            rid: 'qq:0039MnYb0qxYAc',
            title: '晴天',
            artist: '周杰伦',
            position: const Duration(seconds: 11),
            tracking: 0.7,
            chain: [fetcher],
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(fetcher.calls, 1);
    expect(find.text('第二句'), findsOneWidget);
    expect(sizeOf(tester, '第二句'), 28);
  });

  testWidgets('non-netease music empty', (tester) async {
    final emptyFetcher = _TestFetcher('empty', null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LyricsPane(
            rid: 'kg:1234567890abcdef',
            title: '未知曲目',
            position: Duration.zero,
            tracking: 0.7,
            chain: [emptyFetcher],
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无歌词'), findsOneWidget);
    expect(find.textContaining('网易云、lrclib、酷狗都没收录'), findsOneWidget);
  });

  testWidgets('audiobook rid does not hit chain', (tester) async {
    final fetcher = _TestFetcher('mock', lrc);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LyricsPane(
            rid: 'kuwo:book_99999:ep_1',
            title: '斗罗大陆',
            position: Duration.zero,
            tracking: 0.7,
            chain: [fetcher],
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(fetcher.calls, 0);
    expect(find.text('暂无歌词'), findsOneWidget);
    expect(find.textContaining('有声书没有配套歌词'), findsOneWidget);
  });

  testWidgets('长按歌词行：原文 + 译文一起进剪贴板，并提示「已复制歌词」', (tester) async {
    final bilingual = LyricParser.parse(
      '[00:01.00]First line\n[00:10.00]Second line',
      translation: '[00:10.00]第二句',
    );
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    await tester.pumpWidget(host(loader: (id) async => bilingual));
    await tester.pumpAndSettle();

    // 当前行是 11s 落到的「第二句」；长按整行（含译文区）都要吃。
    await tester.longPress(find.text('第二句'));
    // host() 里没挂 ToastLayer，所以直接读全局提示通道。
    await tester.pump();
    expect(toastMsg.value, '已复制歌词');

    await tester.pumpAndSettle();
    expect(copied, <String>['Second line\n第二句'], reason: '有译文就两行一起复制');
    // 吐司自己挂了 2.1s 的计时器，测试结束前得让它烧完。
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('长按没有译文的歌词行：只复制原文', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    await tester.longPress(find.text('第一句'));
    await tester.pumpAndSettle();
    expect(copied, <String>['第一句']);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('不给跳转（听书页那种纯展示）时长按也能复制', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    // host() 默认不传 onSeek —— 正是纯展示分支。
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    await tester.longPress(find.text('第二句'));
    await tester.pumpAndSettle();
    expect(copied, <String>['第二句']);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('给了控制区锚点：当前行抬到渐隐带之上，不再被底部按钮吃掉', (tester) async {
    // 两句歌词时首尾余量不够滚到高位（会被夹到 maxScrollExtent），
    // 这里用十句，测的是落点公式本身，不是夹取边界。
    final long = LyricParser.parse(
      [
        for (var i = 0; i < 10; i++)
          '[00:' +
              (i * 5).toString().padLeft(2, '0') +
              '.00]第' +
              (i + 1).toString() +
              '句',
      ].join('\n'),
    );

    Future<double> pixelsOf(double? controlsTop) async {
      await tester.pumpWidget(
        host(
          controlsTop: controlsTop,
          position: const Duration(seconds: 26),
          loader: (id) async => long,
        ),
      );
      await tester.pumpAndSettle();
      return tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position
          .pixels;
    }

    // 无锚点（听书页）：视口中点 308 / 2 = 154。
    final plain = await pixelsOf(null);
    // 有锚点：源码口径 topFade(20) + 48 = 68。
    final lifted = await pixelsOf(200);
    final focus = AmLayout.lyricFocusY(
      height: 308,
      topFade: 20,
      controlsTop: 200,
    );
    expect(focus, closeTo(68, 0.001));
    expect(focus, lessThan(154));
    // 落点越高，列表要多滚「视口中点 - 落点」那么多。
    expect(lifted, greaterThan(plain));
    expect(lifted - plain, closeTo(154 - focus, 0.001));
  });

  testWidgets('还没到第一句：首句先停在可视落点上，不在屏幕下半截', (tester) async {
    // 第一句 5 秒才唱；position=0 时 indexAt 返回 -1。旧实现不做任何定位，
    // ListView 停在顶部 padding 上，首句落在视口正中（308/2=154）。
    final long = LyricParser.parse(
      [
        for (var i = 0; i < 10; i++)
          '[00:' +
              (i * 5 + 5).toString().padLeft(2, '0') +
              '.00]第' +
              (i + 1).toString() +
              '句',
      ].join('\n'),
    );

    await tester.pumpWidget(
      host(
        position: Duration.zero,
        controlsTop: 200,
        loader: (id) async => long,
      ),
    );
    await tester.pumpAndSettle();

    final center =
        tester.getCenter(find.text('第1句')).dy -
        tester.getTopLeft(find.byType(LyricsPane)).dy;
    final focus = AmLayout.lyricFocusY(
      height: 308,
      topFade: 20,
      controlsTop: 200,
    );
    expect(focus, closeTo(68, 0.001));
    expect(center, closeTo(focus, 10));
    // 不是旧行为那张「整屏正中」。
    expect(center, lessThan(154 - 20));
  });

  testWidgets('视口高度变了会重新居中，当前句不跟着首尾垫高漂走', (tester) async {
    // 首尾垫高是 h/2：视口一变，内容整体就平移 Δh/2。不重新定位的话，当前句
    // 会跟着垫高一起上下漂（真机上表现为进歌词头一帧停偏 40dp 左右）。
    final long = LyricParser.parse(
      [
        for (var i = 0; i < 10; i++)
          '[00:${(i * 5).toString().padLeft(2, '0')}.00]第${i + 1}句',
      ].join('\n'),
    );

    Widget pane(double h) => MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: SizedBox(
            width: 308,
            height: h,
            child: LyricsPane(
              rid: 'wy:1',
              position: const Duration(seconds: 26),
              tracking: 0.7,
              onTap: () {},
              loader: (id) async => long,
              controlsTop: 200,
            ),
          ),
        ),
      ),
    );

    double centerInPane(WidgetTester t) =>
        t.getCenter(find.text('第6句')).dy -
        t.getTopLeft(find.byType(LyricsPane)).dy;

    await tester.pumpWidget(pane(308));
    await tester.pumpAndSettle();
    expect(
      centerInPane(tester),
      closeTo(
        AmLayout.lyricFocusY(height: 308, topFade: 20, controlsTop: 200),
        10,
      ),
    );

    await tester.pumpWidget(pane(240));
    await tester.pumpAndSettle();
    expect(
      centerInPane(tester),
      closeTo(
        AmLayout.lyricFocusY(height: 240, topFade: 20, controlsTop: 200),
        10,
      ),
    );
  });
}

class _TestFetcher implements LyricFetcher {
  _TestFetcher(this.name, this.result);
  @override
  final String name;
  final Lrc? result;
  int calls = 0;
  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    calls++;
    return result;
  }
}
