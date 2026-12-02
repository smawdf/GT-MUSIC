import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/ui/interlude_dots.dart';
import 'package:gt_listen/ui/lyrics_view.dart';

/// 间奏呼吸点：规格（AMLL interlude-dots）与在歌词页里的出现条件。
void main() {
  // 取词结果有进程内缓存：不清的话上一个用例的歌词会漏到下一个（rid 相同就不重新取词）。
  setUp(clearLyricFallbackCache);

  group('InterludeDotsPolicy', () {
    test('规格照抄 AMLL：3 点 / 0.3em / 0.18em / 4s / 0.4↔1.25 / 0.2↔0.9', () {
      expect(InterludeDotsPolicy.count, 3);
      expect(InterludeDotsPolicy.diameterEm, 0.3);
      expect(InterludeDotsPolicy.gapEm, 0.18);
      // 源码注释写明 gap:直径 = 0.6:1
      expect(
        InterludeDotsPolicy.gapEm / InterludeDotsPolicy.diameterEm,
        closeTo(0.6, 1e-9),
      );
      expect(InterludeDotsPolicy.period, const Duration(milliseconds: 4000));
      expect(InterludeDotsPolicy.scaleMin, 0.4);
      expect(InterludeDotsPolicy.scaleMax, 1.25);
      expect(InterludeDotsPolicy.alphaMin, 0.2);
      expect(InterludeDotsPolicy.alphaMax, 0.9);
      expect(
        InterludeDotsPolicy.enterStagger,
        const Duration(milliseconds: 80),
      );
      expect(InterludeDotsPolicy.enterFade, const Duration(milliseconds: 750));
      expect(InterludeDotsPolicy.exitHold, const Duration(milliseconds: 750));
      expect(InterludeDotsPolicy.exitFade, const Duration(milliseconds: 250));
    });

    test('呼吸量 0..1，且一轮里恰好暗到底再亮到顶', () {
      expect(InterludeDotsPolicy.breathe(0, 0), closeTo(0, 1e-9));
      expect(InterludeDotsPolicy.breathe(0, 0.5), closeTo(1, 1e-9));
      for (var i = 0; i < 3; i++) {
        for (var k = 0; k <= 20; k++) {
          final t = k / 20;
          final s = InterludeDotsPolicy.scaleOf(i, t);
          final a = InterludeDotsPolicy.alphaOf(i, t);
          expect(s, greaterThanOrEqualTo(0.4 - 1e-9));
          expect(s, lessThanOrEqualTo(1.25 + 1e-9));
          expect(a, greaterThanOrEqualTo(0.2 - 1e-9));
          expect(a, lessThanOrEqualTo(0.9 + 1e-9));
        }
      }
    });

    test('三点错峰：同一时刻不共相位（80ms / 4000ms = 0.02）', () {
      expect(
        InterludeDotsPolicy.breathe(0, 0.0),
        isNot(closeTo(InterludeDotsPolicy.breathe(1, 0.0), 1e-6)),
      );
      // 错峰量正好是 80ms 在一轮里的占比
      expect(
        InterludeDotsPolicy.breathe(0, 0.02),
        closeTo(InterludeDotsPolicy.breathe(1, 0.0), 1e-9),
      );
    });

    test('占比高度 = 直径 + 0.7em 余量', () {
      expect(InterludeDotsPolicy.diameter(100), 30);
      expect(InterludeDotsPolicy.gap(100), 18);
      expect(InterludeDotsPolicy.rowHeight(100), 100);
    });
  });

  testWidgets('渲染 3 个点，直径跟着 em 走，颜色随时间呼吸', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              height: 80,
              child: InterludeDots(em: 100, color: Colors.white),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final dots = find.descendant(
      of: find.byType(InterludeDots),
      matching: find.byType(Transform),
    );
    expect(dots, findsNWidgets(3));
    final boxes = tester
        .widgetList<Container>(
          find.descendant(
            of: find.byType(InterludeDots),
            matching: find.byType(Container),
          ),
        )
        .toList();
    expect(boxes.length, 3);
    for (var i = 0; i < 3; i++) {
      final size = tester.getSize(
        find
            .descendant(
              of: find.byType(InterludeDots),
              matching: find.byType(Container),
            )
            .at(i),
      );
      // 1em = 100dp 时点直径 0.3em = 30dp
      expect(size.width, 30);
      expect(size.height, 30);
    }
    double alphaOf(Container c) => ((c.decoration! as BoxDecoration).color!).a;
    final before = boxes.map(alphaOf).toList();
    await tester.pump(const Duration(milliseconds: 1000));
    final after = tester
        .widgetList<Container>(
          find.descendant(
            of: find.byType(InterludeDots),
            matching: find.byType(Container),
          ),
        )
        .map(alphaOf)
        .toList();
    expect(after, isNot(before));
  });

  group('歌词页里的出现条件', () {
    final lrc = LyricParser.parse('[00:01.00]第一句\n[00:30.00]第二句');

    Widget host(Duration position) => MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: SizedBox(
            width: 308,
            height: 308,
            child: LyricsPane(
              rid: 'wy:1',
              position: position,
              tracking: 0.7,
              onTap: () {},
              loader: (id) async => lrc,
            ),
          ),
        ),
      ),
    );

    testWidgets('空档 ≥10s 时出现，回到正常行就消失', (tester) async {
      await tester.pumpWidget(host(const Duration(seconds: 15)));
      await tester.pump();
      await tester.pump();
      // 第一句 1s 起、第二句 30s 起：15s 在空档里
      expect(find.byType(InterludeDots), findsOneWidget);

      await tester.pumpWidget(host(const Duration(seconds: 31)));
      await tester.pump();
      await tester.pump();
      // 31s 已经是末句，没有下一句，也就没有空档
      expect(find.byType(InterludeDots), findsNothing);
    });

    testWidgets('普通行距（<10s）不出现', (tester) async {
      // 先清空：pumpWidget 会按 widget 类型复用 Element，同一个 LyricsPane 的
      // State（连同上一个用例的 _lrc）会活到这一棵新树上，rid 没变就不重新取词。
      await tester.pumpWidget(const SizedBox.shrink());
      final tight = LyricParser.parse('[00:01.00]第一句\n[00:05.00]第二句');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 308,
                height: 308,
                child: LyricsPane(
                  rid: 'wy:1',
                  position: const Duration(seconds: 2),
                  tracking: 0.7,
                  onTap: () {},
                  loader: (id) async => tight,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(InterludeDots), findsNothing);
    });
  });
}
