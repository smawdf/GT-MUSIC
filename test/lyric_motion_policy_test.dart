import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';

/// 歌词运动的两个纯策略：跨行滚动时长、窄视口模糊。
void main() {
  group('lyricScrollDuration（KLyrics √距离 + AMLL interval 映射）', () {
    test('跳得越远给得越久，但增幅收敛', () {
      final one = AmLayout.lyricScrollDuration(1);
      final four = AmLayout.lyricScrollDuration(4);
      final nine = AmLayout.lyricScrollDuration(9);
      expect(one.inMilliseconds, 400); // 300 + 100×√1
      expect(four.inMilliseconds, 500); // 300 + 100×√4
      expect(nine.inMilliseconds, 600); // 300 + 100×√9
      expect(one.inMilliseconds, lessThan(four.inMilliseconds));
      expect(four.inMilliseconds, lessThan(nine.inMilliseconds));
      // 12 行封顶，不能无限长
      expect(
        AmLayout.lyricScrollDuration(40).inMilliseconds,
        AmLayout.lyricScrollDuration(12).inMilliseconds,
      );
    });

    test('行间隔越短越干脆，越长越从容（AMLL stiffness 反比）', () {
      final fast = AmLayout.lyricScrollDuration(
        1,
        interval: const Duration(milliseconds: 100),
      );
      final slow = AmLayout.lyricScrollDuration(
        1,
        interval: const Duration(milliseconds: 800),
      );
      expect(fast.inMilliseconds, 320); // 400 × 0.80
      expect(slow.inMilliseconds, 480); // 400 × 1.20
      expect(fast.inMilliseconds, lessThan(slow.inMilliseconds));
      // interval 超界要夹在 [100, 800]
      expect(
        AmLayout.lyricScrollDuration(
          1,
          interval: const Duration(milliseconds: 40),
        ).inMilliseconds,
        fast.inMilliseconds,
      );
      expect(
        AmLayout.lyricScrollDuration(
          1,
          interval: const Duration(seconds: 5),
        ).inMilliseconds,
        slow.inMilliseconds,
      );
    });

    test('结果夹在 240..900ms，绝不吐 0 或负数', () {
      for (var d = -5; d <= 20; d++) {
        final ms = AmLayout.lyricScrollDuration(d).inMilliseconds;
        expect(ms, greaterThanOrEqualTo(240));
        expect(ms, lessThanOrEqualTo(900));
      }
      expect(
        AmLayout.lyricScrollDuration(1).inMilliseconds,
        AmLayout.lyricScrollDuration(-1).inMilliseconds,
      );
    });
  });

  group('窄视口模糊（AMLL narrowViewport ×0.8）', () {
    test('窄屏整表乘 0.8，当前行仍为 0', () {
      expect(AmLayout.lyricNarrowWidth, 400);
      expect(AmLayout.lyricNarrowBlurScale, 0.8);
      expect(AmLayout.lyricBlurPx(0, narrow: true), 0);
      expect(AmLayout.lyricBlurPx(1, narrow: true), closeTo(8 * 0.8, 1e-9));
      expect(AmLayout.lyricBlurPx(-1, narrow: true), closeTo(13 * 0.8, 1e-9));
      expect(AmLayout.lyricBlurPx(4, narrow: true), closeTo(22 * 0.8, 1e-9));
    });

    test('前奏以首行为锚，窄屏仍整体乘 0.8', () {
      // 无当前行时调用方以首行为锚（offset = 行号），首句不再顶格糊。
      expect(AmLayout.lyricBlurPx(0, narrow: true), 0);
      expect(AmLayout.lyricBlurPx(3, narrow: true), closeTo(17 * 0.8, 1e-9));
    });

    test('宽屏（narrow 默认 false）数值不变，老断言继续成立', () {
      expect(AmLayout.lyricBlurPx(-1), 13);
      expect(AmLayout.lyricBlurPx(1), 8);
      expect(AmLayout.lyricBlurPx(3), 17);
    });
  });

  test('手动滚动后恢复自动跟随是 2.5s（accompanist autoScrollResumeDelay）', () {
    expect(AmLayout.lyricFollowResume, const Duration(milliseconds: 2500));
  });
}
