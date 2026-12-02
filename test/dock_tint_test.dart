import 'dart:ui' show Color, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/dock_tint.dart';

void main() {
  group('选中块是中性透镜，不吃歌曲色', () {
    test('浅色 = 黑 10%，深色 = 白 10%', () {
      expect(kDockIndicatorLight, const Color(0x1A000000));
      expect(kDockIndicatorDark, const Color(0x1AFFFFFF));
      // α = 0x1A / 255 ≈ 0.102，即源码的 0.10f（8 位量化后不可能精确等于 0.10）。
      expect(kDockIndicatorLight.a, closeTo(0.10, 0.005));
      expect(kDockIndicatorDark.a, closeTo(0.10, 0.005));
    });

    test('两档都完全中性（R=G=B），不夹任何色相', () {
      for (final c in <Color>[kDockIndicatorLight, kDockIndicatorDark]) {
        expect(c.r, c.g);
        expect(c.g, c.b);
      }
    });

    test('按主题取值', () {
      expect(dockIndicatorColor(false), kDockIndicatorLight);
      expect(dockIndicatorColor(true), kDockIndicatorDark);
    });

    test('强调色过渡 600ms（Theme.kt animateColorAsState tween(600)）', () {
      expect(kDockTintFade, const Duration(milliseconds: 600));
    });
  });

  group('几何：Tab 等分与选中块落位', () {
    test('单个 Tab 宽度 = (条宽 - 2×内缩) / 格数', () {
      // 360dp 的底栏、4 格、内缩 4 → (360-8)/4 = 88
      expect(dockItemWidth(360, 4), closeTo(88, 1e-9));
      expect(dockItemWidth(300, 3), closeTo((300 - 8) / 3, 1e-9));
    });

    test('内缩可覆写，负数宽度夹到 0', () {
      expect(dockItemWidth(100, 2, inset: 0), closeTo(50, 1e-9));
      expect(dockItemWidth(4, 4), closeTo(0, 1e-9));
    });

    test('第一格在最左、最后一格贴住右边缘', () {
      const bar = 360.0, h = 60.0;
      final first = dockIndicatorRect(
        barWidth: bar,
        barHeight: h,
        count: 4,
        index: 0,
      );
      final last = dockIndicatorRect(
        barWidth: bar,
        barHeight: h,
        count: 4,
        index: 3,
      );
      expect(first.left, closeTo(kDockItemInset, 1e-9));
      expect(first.top, closeTo(kDockItemInset, 1e-9));
      expect(first.height, closeTo(h - kDockItemInset * 2, 1e-9));
      expect(last.right, closeTo(bar - kDockItemInset, 1e-9));
    });

    test('小数索引 = 滑动过程中的位置', () {
      final mid = dockIndicatorRect(
        barWidth: 360,
        barHeight: 60,
        count: 4,
        index: 1.5,
      );
      expect(mid.left, closeTo(4 + 88 * 1.5, 1e-9));
    });

    test('索引越界夹在有效范围内，不把指示块甩出条外', () {
      final lo = dockIndicatorRect(
        barWidth: 360,
        barHeight: 60,
        count: 4,
        index: -3,
      );
      final hi = dockIndicatorRect(
        barWidth: 360,
        barHeight: 60,
        count: 4,
        index: 9,
      );
      expect(
        lo,
        dockIndicatorRect(barWidth: 360, barHeight: 60, count: 4, index: 0),
      );
      expect(
        hi,
        dockIndicatorRect(barWidth: 360, barHeight: 60, count: 4, index: 3),
      );
    });

    test('0 格不炸（切换模式的过渡帧会出现）', () {
      expect(dockItemWidth(360, 0), closeTo(352, 1e-9));
      final r = dockIndicatorRect(
        barWidth: 360,
        barHeight: 60,
        count: 0,
        index: 0,
      );
      expect(r.width, closeTo(352, 1e-9));
      expect(r, isA<Rect>());
    });
  });
}
