import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/lyric_style.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/lyric_ttml.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/ui/lyrics_view.dart';

/// 歌词的**逐字微浮 + 辉光**，以及**对唱左右对齐 / 背景和声**的渲染。
///
/// 两件事在这里守：纯函数（位移、辉光）的边界值；界面层「只用当前行、尊重减
/// 动态、和声要算进行高、对唱才分左右」这几条不能被后来的改动悄悄改掉。
void main() {
  setUp(clearLyricFallbackCache);

  group('lyricGlyphLift', () {
    test('未唱到不动、唱到一半抬到峰值、唱完柔和回落', () {
      expect(lyricGlyphLift(0), 0);
      expect(lyricGlyphLift(-0.3), 0);
      expect(lyricGlyphLift(0.5), closeTo(-2.0, 1e-9));
      expect(lyricGlyphLift(1.0), closeTo(-0.8, 1e-9));
      expect(lyricGlyphLift(2.0), closeTo(-0.8, 1e-9));
    });

    test('全程连续：相邻取样不跳变，也不会正着往下掉（那是「陷进地里」）', () {
      var prev = lyricGlyphLift(0);
      for (var i = 1; i <= 100; i++) {
        final v = lyricGlyphLift(i / 100);
        expect(v, lessThanOrEqualTo(0.0));
        expect((v - prev).abs(), lessThan(0.1), reason: '$i% 处出现跳变，视觉上就是「顿一下」');
        prev = v;
      }
    });

    test('抬升段确实是「抬起来」：四分之一处已过峰值一半', () {
      expect(lyricGlyphLift(0.25), lessThan(-1.0));
      expect(lyricGlyphLift(0.75), greaterThan(-2.0));
      expect(lyricGlyphLift(0.75), lessThan(-0.8));
    });
  });

  group('lyricGlyphGlow', () {
    const ink = Colors.white;

    test('没唱到就没有辉光（别给未唱的字加脏边）', () {
      expect(lyricGlyphGlow(0, ink, dark: true), isNull);
      expect(lyricGlyphGlow(0.04, ink, dark: true), isNull);
      expect(lyricGlyphGlow(0, ink, dark: false), isNull);
    });

    test('深色：柔和外发光，α 随唱亮进度长到 0.35', () {
      final half = lyricGlyphGlow(0.5, ink, dark: true);
      expect(half, isNotNull);
      expect(half!.length, 1);
      expect(half.single.blurRadius, 8);
      expect(half.single.color.a, closeTo(0.175, 1e-9));

      final full = lyricGlyphGlow(1.0, ink, dark: true);
      expect(full!.single.blurRadius, 8);
      expect(full.single.color.a, closeTo(0.35, 1e-9));
    });

    test('浅色：不出白晕，最多一道极轻的墨影', () {
      final light = lyricGlyphGlow(1.0, Colors.black, dark: false);
      expect(light, isNotNull);
      expect(light!.single.color.a, lessThan(0.1));
      expect(light.single.blurRadius, lessThan(8));
    });
  });

  const duet = '''<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body><div>
<p begin="1.000" end="3.000" ttm:agent="v1"><span begin="1.000" end="3.000">我先唱</span></p>
<p begin="3.000" end="5.000" ttm:agent="v2"><span begin="3.000" end="5.000">你接上</span></p>
<p begin="5.000" end="7.000" ttm:agent="v1"><span begin="5.000" end="7.000">合唱</span></p>
</div></body></tt>''';

  const withBg = '''<tt><body><div>
<p begin="1.000" end="6.000" ttm:agent="v1"><span begin="1.000" end="3.000">主唱一句</span><span ttm:role="x-bg"><span begin="1.500" end="4.000">和声垫底</span></span></p>
<p begin="6.000" end="9.000" ttm:agent="v1"><span begin="6.000" end="9.000">下一句</span></p>
</div></body></tt>''';

  Widget host({
    required Lrc lrc,
    required Duration position,
    LyricAlign align = LyricAlign.center,
    bool disableAnimations = false,
  }) {
    final pane = SizedBox(
      width: 308,
      height: 308,
      child: LyricsPane(
        rid: 'wy:1',
        position: position,
        tracking: 0.7,
        lyricAlign: align,
        onTap: () {},
        loader: (_) async => lrc,
      ),
    );
    return MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Builder(
          builder: (ctx) {
            final child = Center(child: pane);
            if (!disableAnimations) return child;
            return MediaQuery(
              data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
              child: child,
            );
          },
        ),
      ),
    );
  }

  TextAlign? alignOf(WidgetTester tester, String text) =>
      tester.renderObject<RenderParagraph>(find.text(text)).textAlign;

  /// 逐字 span（有文字的那些），按顺序。
  List<TextSpan> spansOf(WidgetTester tester, String text) {
    final rp = tester.renderObject<RenderParagraph>(find.text(text));
    final out = <TextSpan>[];
    void walk(InlineSpan span) {
      if (span is! TextSpan) return;
      if ((span.text ?? '').isNotEmpty) out.add(span);
      for (final c in span.children ?? const <InlineSpan>[]) {
        walk(c);
      }
    }

    walk(rp.text);
    return out;
  }

  group('对唱左右对齐', () {
    testWidgets('主声部靠左、次声部靠右，单人设置被让位', (tester) async {
      final lrc = LyricTtml.parse(duet);
      expect(lrc.hasDuet, isTrue);
      await tester.pumpWidget(
        host(
          lrc: lrc,
          position: const Duration(milliseconds: 3500),
          // 用户设的是居中：对唱时也必须按声部分边，不能被它盖掉。
          align: LyricAlign.center,
        ),
      );
      await tester.pumpAndSettle();

      expect(alignOf(tester, '我先唱'), TextAlign.left);
      expect(alignOf(tester, '你接上'), TextAlign.right, reason: 'v2 是接唱的那一半');
      expect(alignOf(tester, '合唱'), TextAlign.left);
    });

    testWidgets('单声部歌：完全沿用用户设置的对齐', (tester) async {
      final single = LyricTtml.parse('''<tt><body><div>
<p begin="1.000" end="3.000" ttm:agent="v1"><span begin="1.000" end="3.000">一个人唱</span></p>
<p begin="3.000" end="5.000" ttm:agent="v1"><span begin="3.000" end="5.000">还是我</span></p>
</div></body></tt>''');
      expect(single.hasDuet, isFalse);

      await tester.pumpWidget(
        host(lrc: single, position: const Duration(milliseconds: 500)),
      );
      await tester.pumpAndSettle();
      expect(alignOf(tester, '一个人唱'), TextAlign.center);

      await tester.pumpWidget(
        host(
          lrc: single,
          position: const Duration(milliseconds: 500),
          align: LyricAlign.left,
        ),
      );
      await tester.pumpAndSettle();
      expect(alignOf(tester, '一个人唱'), TextAlign.left);
      expect(alignOf(tester, '还是我'), TextAlign.left);
    });
  });

  group('背景和声', () {
    testWidgets('和声小字带括号显示在主行下方，行高容得下、不压下一句', (tester) async {
      await tester.pumpWidget(
        host(
          lrc: LyricTtml.parse(withBg),
          position: const Duration(seconds: 2),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('主唱一句'), findsOneWidget);
      expect(find.text('(和声垫底)'), findsOneWidget, reason: '没自带括号就补一层');
      expect(tester.takeException(), isNull);

      final main = tester.getRect(find.text('主唱一句'));
      final bg = tester.getRect(find.text('(和声垫底)'));
      final next = tester.getRect(find.text('下一句'));
      expect(bg.height, greaterThan(0), reason: '和声要真的排出来，不能是 0 高度的空气');
      expect(bg.top, greaterThanOrEqualTo(main.bottom - 0.5), reason: '在主行下方');
      expect(
        next.top,
        greaterThanOrEqualTo(bg.bottom - 0.5),
        reason: '行高没算和声的话，下一行会压在和声上（等于被裁掉）',
      );
      // 和声字号明显小于主行（约 0.68 倍），否则它跟主唱抢读秒。
      final mainSize = tester
          .renderObject<RenderParagraph>(find.text('主唱一句'))
          .text
          .style
          ?.fontSize;
      final bgSize = tester
          .renderObject<RenderParagraph>(find.text('(和声垫底)'))
          .text
          .style
          ?.fontSize;
      expect(bgSize, isNotNull);
      expect(bgSize!, lessThan(mainSize!));
    });

    testWidgets('和声跟着本行对齐（对唱时靠右的次声部，和声也靠右）', (tester) async {
      final lrc = LyricTtml.parse('''<tt><body><div>
<p begin="1.000" end="4.000" ttm:agent="v1"><span begin="1.000" end="4.000">我先唱</span></p>
<p begin="4.000" end="8.000" ttm:agent="v2"><span begin="4.000" end="6.000">你来</span><span ttm:role="x-bg"><span begin="5.000" end="7.000">垫一句</span></span></p>
</div></body></tt>''');
      await tester.pumpWidget(
        host(lrc: lrc, position: const Duration(milliseconds: 5500)),
      );
      await tester.pumpAndSettle();
      expect(alignOf(tester, '你来'), TextAlign.right);
      expect(alignOf(tester, '(垫一句)'), TextAlign.right);
    });
  });

  group('当前行逐字微浮 + 辉光', () {
    final worded = LyricTtml.parse('''<tt><body><div>
<p begin="1.000" end="5.000" ttm:agent="v1"><span begin="1.000" end="3.000">你</span><span begin="3.000" end="5.000">好</span></p>
</div></body></tt>''');

    testWidgets('唱到一半：已唱的字带辉光，整行按正在唱的字上浮', (tester) async {
      await tester.pumpWidget(
        host(lrc: worded, position: const Duration(seconds: 2)),
      );
      await tester.pumpAndSettle();

      final spans = spansOf(tester, '你好');
      expect(spans.length, 2);
      final lit = spans.first.style!.shadows;
      expect(lit, isNotNull, reason: '正在唱的字要有柔和辉光');
      expect(lit!.single.blurRadius, 8);
      expect(lit.single.color.a, closeTo(0.175, 1e-6));
      expect(spans.last.style!.shadows, isNull, reason: '还没唱到的字不加影子');

      final transform = tester.widget<Transform>(
        find.byKey(kLyricGlyphLiftKey),
      );
      final dy = transform.transform.storage[13];
      expect(dy, closeTo(-2.0, 0.01), reason: '半个字的位置就是微浮的峰值');
    });

    testWidgets('还没有字被唱到时不上浮', (tester) async {
      final lrc = LyricTtml.parse('''<tt><body><div>
<p begin="5.000" end="9.000"><span begin="5.000" end="7.000">还</span><span begin="7.000" end="9.000">没</span></p>
<p begin="1.000" end="4.000"><span begin="1.000" end="4.000">上一句</span></p>
</div></body></tt>''');
      await tester.pumpWidget(
        host(lrc: lrc, position: const Duration(seconds: 5)),
      );
      await tester.pumpAndSettle();
      // 行首那一帧 lit == 0：位移为 0，连 Transform 都不该挂。
      expect(find.byKey(kLyricGlyphLiftKey), findsNothing);
    });

    testWidgets('减动态：位移归零，渐亮与辉光仍然在', (tester) async {
      await tester.pumpWidget(
        host(
          lrc: worded,
          position: const Duration(seconds: 2),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(kLyricGlyphLiftKey), findsNothing);
      // 「亮到哪」这条信息通道不能一起关掉 —— 关掉就不知道唱到哪个字了。
      final spans = spansOf(tester, '你好');
      expect(spans.first.style!.color!.a, greaterThan(0.42));
      expect(spans.last.style!.color!.a, closeTo(0.42, 0.001));
    });

    testWidgets('只有当前行挂微浮层，其余行还是纯文本', (tester) async {
      await tester.pumpWidget(
        host(
          lrc: LyricTtml.parse(duet),
          position: const Duration(milliseconds: 4000),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(kLyricGlyphLiftKey), findsOneWidget, reason: '只有一行');
      final other = spansOf(tester, '我先唱');
      expect(other.length, 1, reason: '非当前行不逐字拆 span（省掉每帧重建）');
      expect(other.single.style!.shadows, isNull, reason: '非当前行不加辉光');
      final cur = spansOf(tester, '你接上');
      expect(cur.length, 3);
      expect(cur.first.style!.shadows, isNotNull);
    });
  });

  testWidgets('没唱到第一句时也不挂微浮层', (tester) async {
    await tester.pumpWidget(
      host(lrc: LyricTtml.parse(duet), position: Duration.zero),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(kLyricGlyphLiftKey), findsNothing);
  });
}
