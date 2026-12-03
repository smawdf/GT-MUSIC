import 'dart:ui' show Color, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/dock_tint.dart';

void main() {
  group('选中块是半透白药丸（2026-12-03），不吃歌曲色', () {
    test('浅色 = 白 30%，深色 = 白 22%（玻璃从胶囊里透上来）', () {
      // 实心白（Issue #6）会把底下的液态玻璃整块盖住；半透白只提亮一档。
      expect(kDockIndicatorLight, const Color(0x4DFFFFFF));
      expect(kDockIndicatorDark, const Color(0x38FFFFFF));
      expect(kDockIndicatorLight.a, closeTo(0.30, 0.005));
      expect(kDockIndicatorDark.a, closeTo(0.22, 0.005));
    });

    test('两档都是白（R=G=B 满亮），半透但不夹灰色 / 色相', () {
      for (final c in <Color>[kDockIndicatorLight, kDockIndicatorDark]) {
        expect(c.r, c.g);
        expect(c.g, c.b);
        // 白相不许动：RGB 三通道仍是满亮，深浅只由 α 决定。
        expect(c.r, 1.0);
        // 且必须是半透：α 落在 (0, 0.5) 区间，既不是实心白也不是没有。
        expect(c.a, greaterThan(0.0));
        expect(c.a, lessThan(0.5));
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
