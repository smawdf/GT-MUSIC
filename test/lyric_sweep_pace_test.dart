import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/ui/lyrics_view.dart';

/// 伪逐字扫光的**节奏**：整行 LRC 没有词级时间，扫光只能估。
///
/// 固定 220ms/字 的旧估值在慢歌上会把一行提前唱完 —— 字冲到人声前面先亮
/// （「还没唱就已经高亮」）。这里守两口：
/// 1. [Lrc.sweepCharMs] 用这首歌自己的「间隔 ÷ 字数」中位语速；
/// 2. 界面按这个语速铺满整行，不再用 220 一口气冲完。
void main() {
  setUp(clearLyricFallbackCache);

  // 8 句 × 10 字，每句间隔 4s → 400ms/字（典型慢歌）。旧逻辑会按 220 走。
  // 每句用旋转过的十个字，保证行文本两两不同（find.text 才能定位当前行）。
  const digits = '零一二三四五六七八九';
  String lineText(int i) =>
      digits.substring(i % 10) + digits.substring(0, i % 10);
  final paced = LyricParser.parse(
    <String>[
      for (var i = 0; i < 8; i++)
        '[00:${(i * 4).toString().padLeft(2, '0')}.00]${lineText(i)}',
    ].join('\n'),
  );

  group('Lrc.sweepCharMs 取本曲中位语速', () {
    test('8 句 × 10 字 / 间隔 4s → 约 400ms/字', () {
      expect(paced.sweepCharMs, 400);
    });

    test('间奏（长空档）不参与，样本不足回落 220', () {
      // 两句之间 15s 的长空档被剔除，只剩不足 3 个样本 → 回落默认值。
      final sparse = LyricParser.parse(
        '[00:00.00]一二三四五六七八九十\n[00:15.00]一二三四五六七八九十',
      );
      expect(sparse.sweepCharMs, LyricLine.sweepCharMs);
    });

    test('快歌（间隔短）取到更快的语速', () {
      final fast = LyricParser.parse(
        <String>[
          for (var i = 0; i < 6; i++)
            '[00:${(i * 2).toString().padLeft(2, '0')}.00]一二三四五六七八九十',
        ].join('\n'),
      );
      // 2s / 10 字 = 200ms/字
      expect(fast.sweepCharMs, 200);
    });
  });

  group('按语速铺满整行，不再提前冲完', () {
    test('10 字 / 4s 间隔：字数 × 语速 + 200 超过间隔就按整段间隔走', () {
      final line = paced.lines.first;
      final span = const Duration(seconds: 4);
      expect(line.sweepSpan(span, charMs: paced.sweepCharMs), span);
      final glyphs = line.sweepGlyphs(span, charMs: paced.sweepCharMs);
      expect(glyphs.length, 10);
      // 每字 ≈ 400ms，最后一个字在行尾附近收住 —— 而不是 2.4s 就全亮。
      expect(glyphs.first.dur.inMilliseconds, 400);
      expect(glyphs.last.end.inMilliseconds, 4000);
    });
  });

  Widget host(Lrc lrc, Duration position) => MaterialApp(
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
            loader: (_) async => lrc,
          ),
        ),
      ),
    ),
  );

  List<double> alphasOf(WidgetTester tester, String text) {
    final rp = tester.renderObject<RenderParagraph>(find.text(text));
    final out = <double>[];
    void walk(InlineSpan span) {
      if (span is! TextSpan) return;
      final t = span.text ?? '';
      if (t.isNotEmpty && t.trim().isNotEmpty) {
        out.add((span.style?.color?.a ?? -1).toDouble());
      }
      for (final c in span.children ?? const <InlineSpan>[]) {
        walk(c);
      }
    }

    walk(rp.text);
    return out;
  }

  testWidgets('唱到 1s 时只亮约前两字，第五字仍暗 —— 不再整行冲到人声前面', (tester) async {
    await tester.pumpWidget(host(paced, const Duration(milliseconds: 1000)));
    // 只解析取词，不让 Ticker 外推（pumpAndSettle 会额外推 320ms）。
    await tester.pump();
    await tester.pump();

    final a = alphasOf(tester, lineText(0));
    expect(a.length, 10);
    final fullyLit = a.where((v) => v >= 0.999).length;
    expect(fullyLit, lessThanOrEqualTo(2), reason: '1s 只唱到第二字，不能让前四字全亮');
    expect(a[4], closeTo(0.42, 0.001), reason: '第五字还没唱到，必须还暗着');
  });
}
