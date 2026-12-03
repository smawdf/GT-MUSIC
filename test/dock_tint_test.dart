import 'dart:ui' show Color, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/dock_tint.dart';

void main() {
  group('选中块是纯净白色药丸（Issue #6），不吃歌曲色', () {
    test('浅色 = 纯白，深色 = 清透纯白（无灰色感）', () {
      // Issue #6：浅色彻底去掉 10% 灰黑，深色同样不再用 10% 暗灰。
      expect(kDockIndicatorLight, const Color(0xFFFFFFFF));
      expect(kDockIndicatorDark, const Color(0xF5FFFFFF));
      expect(kDockIndicatorLight.a, closeTo(1.0, 0.001));
      expect(kDockIndicatorDark.a, closeTo(0.96, 0.005));
    });

    test('两档都是白（R=G=B 且接近满亮），不夹任何灰色 / 色相', () {
      for (final c in <Color>[kDockIndicatorLight, kDockIndicatorDark]) {
        expect(c.r, c.g);
        expect(c.g, c.b);
        // 纯净高亮白：RGB 三通道都必须接近 1.0，否则又会透出灰色感。
        expect(c.r, greaterThanOrEqualTo(0.96));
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
