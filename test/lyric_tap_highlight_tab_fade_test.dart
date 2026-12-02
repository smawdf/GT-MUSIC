import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/ui/lyrics_view.dart';

import 'package:gt_listen/main.dart' show TabFadeSwitcher;

/// Task 28：歌词行点击寻址圆角高光 + 底部 Tab 140ms 柔和淡入。
void main() {
  setUp(clearLyricFallbackCache);

  group('lyricTapHighlightAlpha', () {
    test('深色底峰值 0.14、浅色底峰值 0.08', () {
      expect(lyricTapHighlightAlpha(0, dark: true), 0.14);
      expect(lyricTapHighlightAlpha(0, dark: false), 0.08);
    });

    test('0.5 介于 0 与峰值之间', () {
      final mid = lyricTapHighlightAlpha(0.5, dark: true);
      expect(mid, greaterThan(0));
      expect(mid, lessThan(0.14));
      final midLight = lyricTapHighlightAlpha(0.5, dark: false);
      expect(midLight, greaterThan(0));
      expect(midLight, lessThan(0.08));
    });

    test('1.0 归零，reduced 恒零', () {
      expect(lyricTapHighlightAlpha(1.0, dark: true), 0.0);
      expect(lyricTapHighlightAlpha(1.0, dark: false), 0.0);
      expect(lyricTapHighlightAlpha(0, dark: true, reduced: true), 0.0);
      expect(lyricTapHighlightAlpha(0.5, dark: false, reduced: true), 0.0);
      expect(lyricTapHighlightAlpha(1, dark: false, reduced: true), 0.0);
    });
  });

  final lrc = LyricParser.parse('[00:01.00]第一句\n[00:10.00]第二句');

  Widget paneHost({
    required List<Duration> seeks,
    VoidCallback? onTap,
    MediaQueryData? media,
  }) {
    Widget pane = LyricsPane(
      rid: 'wy:1',
      // 2s 落在第 0 行（第一句），第 1 行（第二句）是非当前行。
      position: const Duration(seconds: 2),
      tracking: 0.7,
      onTap: onTap ?? () {},
      onSeek: seeks.add,
      loader: (_) async => lrc,
    );
    if (media != null) {
      pane = MediaQuery(data: media, child: pane);
    }
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(width: 308, height: 308, child: pane),
        ),
      ),
    );
  }

  testWidgets('点非当前行：触发 onSeek 并立刻挂圆角 12dp 非零高光；240ms 后自动消失',
      (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(paneHost(seeks: seeks));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('lyric-tap-highlight-1')),
        findsNothing);

    await tester.tap(find.text('第二句'));
    await tester.pump();

    expect(seeks, <Duration>[const Duration(seconds: 10)]);
    final highlight = find.byKey(const ValueKey<String>('lyric-tap-highlight-1'));
    expect(highlight, findsOneWidget);
    final box = tester.widget<DecoratedBox>(highlight);
    final decoration = box.decoration as BoxDecoration;
    expect(decoration.borderRadius, BorderRadius.circular(12));
    final color = decoration.color!;
    // 深色底高光是白色，alpha 在 (0, 0.14] 之间。
    expect(color.r, 1.0);
    expect(color.g, 1.0);
    expect(color.b, 1.0);
    expect(color.a, greaterThan(0));
    expect(color.a, lessThanOrEqualTo(0.14));

    // 时钟走满 240ms（多留 20ms）后状态回调清掉高光。
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('lyric-tap-highlight-1')),
        findsNothing);
  });

  testWidgets('disableAnimations：点非当前行仍 onSeek，但不挂高光', (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(
      paneHost(
        seeks: seeks,
        media: MediaQueryData(disableAnimations: true),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('第二句'));
    await tester.pump();

    expect(seeks, <Duration>[const Duration(seconds: 10)]);
    expect(find.byKey(const ValueKey<String>('lyric-tap-highlight-1')),
        findsNothing);
  });

  Widget fadeHost({
    required int index,
    required Widget child,
    MediaQueryData? media,
    Duration? duration,
    double? startOpacity,
  }) {
    Widget switcher = TabFadeSwitcher(
      index: index,
      duration: duration ?? const Duration(milliseconds: 140),
      startOpacity: startOpacity ?? 0.62,
      child: child,
    );
    if (media != null) {
      switcher = MediaQuery(data: media, child: switcher);
    }
    return MaterialApp(home: Scaffold(body: switcher));
  }

  /// 挂在 TabFadeSwitcher 里的一棵有状态子树，用来验证 IndexedStack 的子树
  /// 在切换前后完全没有被重建（State 计数保住）。
  final retainedKey = GlobalKey<_RetainedState>();

  Widget stackChild(int index) => IndexedStack(
    index: index,
    children: <Widget>[
      const SizedBox(key: ValueKey<String>('tab-page-0')),
      RetainedCounter(key: retainedKey),
    ],
  );

  double opacityOf(WidgetTester tester) =>
      tester.widget<FadeTransition>(
        find.byKey(const ValueKey<String>('tab-fade-transition')),
      ).opacity.value;

  testWidgets('TabFadeSwitcher 冷启动首帧 opacity=1，切换后淡入且子树 State 保留',
      (tester) async {
    await tester.pumpWidget(fadeHost(index: 0, child: stackChild(0)));
    expect(opacityOf(tester), 1.0);
    // IndexedStack 会构建所有子格（只是不显示非当前格），State 从首帧就在。
    final retained = retainedKey.currentState;
    expect(retained, isNotNull);
    expect(retained!.builds, 1);

    await tester.pumpWidget(fadeHost(index: 1, child: stackChild(1)));
    // 切换当帧（未推进时间）：Tween 起点 0.62。
    expect(opacityOf(tester), closeTo(0.62, 0.001));
    // 淡入只是 opacity，IndexedStack 的子树 State 没有被换掉。
    expect(retainedKey.currentState, same(retained));
    final buildsAfterSwitch = retained.builds;

    await tester.pump(const Duration(milliseconds: 160));
    expect(opacityOf(tester), closeTo(1.0, 0.001));
    expect(retainedKey.currentState, same(retained));
    // 淡入期间的所有帧都只改 FadeTransition.opacity，没重建子树。
    expect(retained.builds, buildsAfterSwitch);
  });

  testWidgets('TabFadeSwitcher disableAnimations：切换 index 时 opacity 恒为 1',
      (tester) async {
    final media = MediaQueryData(disableAnimations: true);
    await tester.pumpWidget(
      fadeHost(index: 0, child: stackChild(0), media: media),
    );
    expect(opacityOf(tester), 1.0);

    await tester.pumpWidget(
      fadeHost(index: 1, child: stackChild(1), media: media),
    );
    expect(opacityOf(tester), 1.0);
    await tester.pump(const Duration(milliseconds: 160));
    expect(opacityOf(tester), 1.0);
  });
}

class RetainedCounter extends StatefulWidget {
  const RetainedCounter({super.key});

  @override
  State<RetainedCounter> createState() => _RetainedState();
}

class _RetainedState extends State<RetainedCounter> {
  int builds = 0;

  @override
  Widget build(BuildContext context) {
    builds++;
    return const SizedBox(key: ValueKey<String>('retained-child'));
  }
}
