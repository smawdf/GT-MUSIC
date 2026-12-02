import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/music_lyrics.dart';

void main() {
  group('歌词模糊半径表（对齐 AM++ BidirectionalBlurPolicy）', () {
    test('当前行不糊', () {
      expect(AmLayout.lyricBlurPx(0), 0);
    });

    test('唱过的行：0/13/17/22，四行以后封顶 22', () {
      expect(AmLayout.lyricBlurPx(-1), 13);
      expect(AmLayout.lyricBlurPx(-2), 17);
      expect(AmLayout.lyricBlurPx(-3), 22);
      expect(AmLayout.lyricBlurPx(-9), 22);
    });

    test('还没到的行：0/8/13/17/22 —— 比唱过的同距离行更糊', () {
      expect(AmLayout.lyricBlurPx(1), 8);
      expect(AmLayout.lyricBlurPx(2), 13);
      expect(AmLayout.lyricBlurPx(3), 17);
      expect(AmLayout.lyricBlurPx(4), 22);
      expect(
        AmLayout.lyricBlurPx(2),
        lessThan(AmLayout.lyricBlurPx(-2)),
        reason: '未来方向每档都要更糊，视线才会停在当前句',
      );
    });

    test('还没到第一句时以首行为锚：首句 0、往后按未来档递糊', () {
      // 前奏里调用方把 offset 算成「行号 − 0」，于是首句等于当前行。
      expect(AmLayout.lyricBlurPx(0), 0);
      expect(AmLayout.lyricBlurPx(1), 8);
      expect(AmLayout.lyricBlurPx(3), 17);
      expect(AmLayout.lyricBlurPx(4), 22);
    });

    test('任何输入都不超过渲染上限', () {
      for (var d = -50; d <= 50; d++) {
        expect(
          AmLayout.lyricBlurPx(d),
          lessThanOrEqualTo(AmLayout.lyricRenderBlurMaxPx),
        );
      }
    });

    test('过渡时长 300ms', () {
      expect(AmLayout.lyricBlurTransition, const Duration(milliseconds: 300));
    });
  });

  group('伪逐字扫光时长估算', () {
    LyricLine lineOf(String text) => LyricLine(at: Duration.zero, text: text);

    test('按语速估，不被间奏拖成龟速', () {
      // 25 字 → 25*220+200 = 5700ms，而不是「到下一句还有 10 秒」的 10 秒
      final line = lineOf('一二三四五六七八九十一二三四五六七八九十一二三四五');
      expect(line.text.runes.length, 25);
      expect(
        line.sweepSpan(const Duration(seconds: 10)),
        const Duration(milliseconds: 5700),
      );
    });

    test('估计值超过真实间隔时按间隔封顶', () {
      final line = lineOf('一二三四五六七八九十');
      expect(
        line.sweepSpan(const Duration(seconds: 2)),
        const Duration(seconds: 2),
      );
    });

    test('最短 700ms：一个字也要看得出亮起来的过程', () {
      expect(
        lineOf('一').sweepSpan(const Duration(seconds: 10)),
        const Duration(milliseconds: 700),
      );
    });

    test('间隔本身比下限还短就按间隔走', () {
      final line = lineOf('一二三四五六七八九十');
      expect(
        line.sweepSpan(const Duration(milliseconds: 300)),
        const Duration(milliseconds: 300),
      );
    });

    test('空行 / 零间隔不产出扫光', () {
      expect(lineOf('').sweepSpan(const Duration(seconds: 3)), Duration.zero);
      expect(lineOf('一二三').sweepSpan(Duration.zero), Duration.zero);
      expect(lineOf('一二三').sweepGlyphs(Duration.zero), isEmpty);
    });

    test('逐字切片正好铺满估算时长，且不越过下一句', () {
      final line = lineOf('一二三四五');
      const available = Duration(seconds: 10);
      final glyphs = line.sweepGlyphs(available);
      expect(glyphs.length, 5);
      expect(glyphs.first.at, line.at);
      expect(glyphs.last.end, line.at + line.sweepSpan(available));
      expect(glyphs.last.end, lessThan(line.at + available));
    });
  });
}
