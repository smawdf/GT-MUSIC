import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/dock_compact.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/core/dock_tint.dart';

/// 底栏「普通 / 紧凑」两态的几何。
///
/// 这些数字不是随便定的，全部来自 MeiloX
/// `gla/glasmio-ui/.../ui/GlassBottomBar.kt`（60/44/0.74/0.82/22/1.5/1.35）。
/// 钉住它们的意义：这三条曲线同时被指示块、未选中格、选中格三处消费，
/// 谁被谁改坏都很难在实机上看出来（p 只在中途停留几十毫秒）。
void main() {
  group('药丸尺寸', () {
    test('普通态就是满宽与 60', () {
      expect(dockSurfaceWidth(320, 0), 320);
      expect(dockSurfaceHeight(60, 0), 60);
    });

    test('紧凑态收成 44 的方（一颗圆）', () {
      expect(dockSurfaceWidth(320, 1), kDockCompactSize);
      expect(dockSurfaceHeight(60, 1), kDockCompactSize);
      expect(kDockCompactSize, 44);
    });

    test('中途线性插值，且越界夹住', () {
      expect(dockSurfaceWidth(320, 0.5), closeTo(182, 0.001));
      expect(dockSurfaceHeight(60, 0.5), closeTo(52, 0.001));
      expect(dockSurfaceWidth(320, -1), 320);
      expect(dockSurfaceWidth(320, 3), kDockCompactSize);
    });
  });

  group('指示块', () {
    test('1 - 1.5p：p=0.667 就退干净', () {
      expect(dockIndicatorAlpha(0), 1);
      expect(dockIndicatorAlpha(0.5), closeTo(0.25, 1e-9));
      expect(dockIndicatorAlpha(0.6667), closeTo(0.0, 1e-3));
      expect(dockIndicatorAlpha(1), 0);
    });
  });

  group('未选中格', () {
    test('1 - 1.35p：p=0.74 退干净', () {
      expect(dockTabAlpha(0), 1);
      expect(dockTabAlpha(0.5), closeTo(0.325, 1e-9));
      expect(dockTabAlpha(0.74), closeTo(0.001, 1e-3));
      expect(dockTabAlpha(1), 0);
    });

    test('缩放到 0.82 地板就停', () {
      expect(dockTabScale(0), 1);
      expect(dockTabScale(0.09), closeTo(0.91, 1e-9));
      expect(dockTabScale(0.3), closeTo(kDockCompactScaleFloor, 1e-9));
      expect(dockTabScale(1), kDockCompactScaleFloor);
    });
  });

  group('选中格', () {
    test('前段不补偿：p ≤ 0.74 图标仍是 28', () {
      expect(dockLateIconScale(0), 1);
      expect(dockLateIconScale(0.5), 1);
      expect(dockLateIconScale(kDockCompactFadeStart), closeTo(1, 1e-9));
    });

    test('p = 1 时 28 × 0.82 × 补偿 = 22', () {
      final scale = dockLateIconScale(1);
      expect(28 * dockTabScale(1) * scale, closeTo(kDockCompactIcon, 1e-6));
    });

    test('补偿是单调的：中途落在 1 与 22 等效值之间', () {
      final mid = dockLateIconScale(0.87);
      expect(mid, lessThan(1));
      expect(mid, greaterThan(dockLateIconScale(1)));
    });
  });

  group('格子矩形', () {
    test('p = 0 退化成四等分，与今天的排布逐像素一致', () {
      final rects = <Rect>[
        for (var i = 0; i < 4; i++)
          dockTabRect(
            expandedWidth: 320,
            surfaceWidth: 320,
            count: 4,
            index: i,
            progress: 0,
            itemHeight: 52,
          ),
      ];
      expect(rects.first.left, kDockItemInset);
      expect(rects.first.width, closeTo((320 - 8) / 4, 1e-9));
      expect(rects.last.left, closeTo(4 + ((320 - 8) / 4) * 3, 1e-9));
      expect(rects.last.right, closeTo(320 - 4, 1e-9));
      for (final r in rects) {
        expect(r.height, 52);
        expect(r.top, kDockItemInset);
      }
    });

    test('p = 1 时四格全部落在 44 里面', () {
      for (var i = 0; i < 4; i++) {
        final r = dockTabRect(
          expandedWidth: 320,
          surfaceWidth: kDockCompactSize,
          count: 4,
          index: i,
          progress: 1,
          itemHeight: 36,
        );
        expect(r.left, greaterThanOrEqualTo(kDockItemInset));
        expect(r.right, lessThanOrEqualTo(kDockCompactSize - kDockItemInset));
        expect(r.width, closeTo((44 - 8) / 4, 1e-9));
      }
    });

    test('居中：p = 0 等于自己那格的中心，p = 1 收敛到药丸中心', () {
      expect(
        dockTabCenter(
          expandedWidth: 320,
          surfaceWidth: 320,
          count: 4,
          index: 1,
          progress: 0,
        ),
        closeTo(4 + (320 - 8) / 4 * 1.5, 1e-9),
      );
      expect(
        dockTabCenter(
          expandedWidth: 320,
          surfaceWidth: kDockCompactSize,
          count: 4,
          index: 3,
          progress: 1,
        ),
        closeTo(kDockCompactSize / 2, 1e-9),
      );
    });
  });

  group('手动展开后不许被惯性帧收回（#16）', () {
    test('没手动展开过：一概不干预', () {
      expect(
        dockManualHold(
          manuallyExpanded: false,
          pixels: 800,
          min: 0,
          fingerDown: false,
        ),
        DockManualHold.none,
      );
    });

    test('惯性滑行（拖拽已结束）再深也保持展开', () {
      expect(
        dockManualHold(
          manuallyExpanded: true,
          pixels: 900,
          min: 0,
          fingerDown: false,
          dragStartPixels: null,
        ),
        DockManualHold.hold,
      );
      // 有起点也不能被惯性帧用来折叠。
      expect(
        dockManualHold(
          manuallyExpanded: true,
          pixels: 900,
          min: 0,
          fingerDown: false,
          dragStartPixels: 100,
        ),
        DockManualHold.hold,
      );
    });

    test('真实手指继续往下滚入内容 24dp 才交还自动收起；往回滚保持展开', () {
      // 往回滚（pixels 变小）：用户在看上面，底栏不该缩回去。
      expect(
        dockManualHold(
          manuallyExpanded: true,
          pixels: 400,
          min: 0,
          fingerDown: true,
          dragStartPixels: 400,
        ),
        DockManualHold.hold,
      );
      expect(
        dockManualHold(
          manuallyExpanded: true,
          pixels: 377,
          min: 0,
          fingerDown: true,
          dragStartPixels: 400,
        ),
        DockManualHold.hold,
      );
      // 继续往下滚但不足 24dp：仍算「还在原地摸」。
      expect(
        dockManualHold(
          manuallyExpanded: true,
          pixels: 423,
          min: 0,
          fingerDown: true,
          dragStartPixels: 400,
        ),
        DockManualHold.hold,
      );
      // 往下滚入内容 >= 24dp：用户明确让内容往下翻，底栏让位。
      expect(
        dockManualHold(
          manuallyExpanded: true,
          pixels: 424,
          min: 0,
          fingerDown: true,
          dragStartPixels: 400,
        ),
        DockManualHold.release,
      );
      expect(
        dockManualHold(
          manuallyExpanded: true,
          pixels: 500,
          min: 0,
          fingerDown: true,
          dragStartPixels: 400,
        ),
        DockManualHold.release,
      );
    });

    test('回到顶部就复位，下一次滚动照常收起', () {
      expect(
        dockManualHold(
          manuallyExpanded: true,
          pixels: kDockTopSlop,
          min: 0,
          fingerDown: true,
          dragStartPixels: 400,
        ),
        DockManualHold.reset,
      );
    });
  });

  group('紧凑态迷你条落位', () {
    test('左右都让出紧凑圆 + 一道缝（对称）', () {
      final b = dockCompactMiniBounds(8);
      // 两侧同口径：紧凑圆外径（50）+ 一道缝（8）= 58。
      expect(b.left, 58);
      expect(b.right, 58);
    });

    test('紧凑圆与播放条同高：50（2026-11-23 起，不再等于展开态 60）', () {
      expect(kDockCompactDiameter, MeiloSkin.dockMiniHeight);
      expect(kDockCompactDiameter, 50);
      expect(kDockCompactDiameter, lessThan(kDockExpandedHeight));
    });

    test('边界之间必须还放得下一根正常宽度的胶囊', () {
      const total = 320.0; // 720 宽屏减两侧留白
      final b = dockCompactMiniBounds(8);
      expect(total - b.left - b.right, greaterThan(150));
    });
  });

  group('滚动位置决定形态（不看方向）', () {
    test('停在顶部：展开成两行', () {
      expect(
        dockPosIntent(pixels: 0, min: 0, compact: true),
        DockScrollIntent.expand,
      );
      // 已经在展开态就不重复触发
      expect(
        dockPosIntent(pixels: 0, min: 0, compact: false),
        DockScrollIntent.none,
      );
    });

    test('过冲/回弹把位置顶到负数一侧也算在顶部', () {
      expect(
        dockPosIntent(pixels: -30, min: 0, compact: true),
        DockScrollIntent.expand,
      );
    });

    test('离开顶部一小截：不动区，保持现状', () {
      for (final px in <double>[3, 10, kDockMergeAfter - 0.1]) {
        expect(
          dockPosIntent(pixels: px, min: 0, compact: false),
          DockScrollIntent.none,
        );
        expect(
          dockPosIntent(pixels: px, min: 0, compact: true),
          DockScrollIntent.none,
        );
      }
    });

    test('真翻出去了：并成一行；翻得再深也不重复触发', () {
      expect(
        dockPosIntent(pixels: kDockMergeAfter, min: 0, compact: false),
        DockScrollIntent.collapse,
      );
      expect(
        dockPosIntent(pixels: 2000, min: 0, compact: true),
        DockScrollIntent.none,
      );
    });

    test('往上滑但没回到顶部：不展开（旧的方向逻辑在这里会乱跳）', () {
      expect(
        dockPosIntent(pixels: 400, min: 0, compact: true),
        DockScrollIntent.none,
      );
    });

    test('min 不是 0 也按「距顶部」算（内嵌列表）', () {
      expect(
        dockPosIntent(pixels: 101, min: 100, compact: true),
        DockScrollIntent.expand,
      );
      expect(
        dockPosIntent(pixels: 400, min: 100, compact: false),
        DockScrollIntent.collapse,
      );
    });
  });

  group('没有迷你条就不收缩', () {
    test('迷你条不在场时，任何滚动都不许动底栏', () {
      expect(dockScrollAllowed(miniPlayerVisible: false), isFalse);
      expect(dockScrollAllowed(miniPlayerVisible: true), isTrue);
    });

    test('Shell 的判定顺序：先过 mini 条这道门，再谈位置', () {
      DockScrollIntent feed(bool mini, double pixels, {required bool compact}) {
        if (!dockScrollAllowed(miniPlayerVisible: mini)) {
          return DockScrollIntent.none;
        }
        return dockPosIntent(pixels: pixels, min: 0, compact: compact);
      }

      expect(feed(false, 800, compact: false), DockScrollIntent.none);
      expect(feed(false, 0, compact: true), DockScrollIntent.none);
      expect(feed(true, 800, compact: false), DockScrollIntent.collapse);
      expect(feed(true, 0, compact: true), DockScrollIntent.expand);
    });
  });

  group('迷你条的封面内距（左端半圆）', () {
    /// 封面左上角到胶囊左端圆心的距离 —— 大于半径就是「超出玻璃」。
    double cornerDistance(double height, double coverSize, double inset) {
      final r = height / 2;
      final dx = r - inset;
      final dy = coverSize / 2; // = r - (h - s) / 2
      return math.sqrt(dx * dx + dy * dy);
    }

    test('50 / 32：四角留在弧内，正好留出 4dp 呼吸', () {
      const h = 50.0, s = 32.0;
      final inset = miniCoverInset(height: h, coverSize: s);
      expect(cornerDistance(h, s, inset), closeTo(h / 2 - 4, 1e-9));
      // 老写法是写死 8dp、封面 36：那时四角离弧线只剩 0.24dp（YG 说的「超出」）。
      expect(cornerDistance(h, 36, 8), greaterThan(h / 2 - 1));
      expect(inset, greaterThan(9));
    });

    test('44 / 28 按同一条公式算：10.7（源码写死 8 只剩 2.2 呼吸）', () {
      const h = 44.0, s = 28.0;
      final inset = miniCoverInset(height: h, coverSize: s);
      expect(inset, closeTo(10.7, 0.1));
      expect(cornerDistance(h, s, inset), closeTo(h / 2 - 4, 1e-9));
      expect(cornerDistance(h, s, 8), closeTo(h / 2 - 2.2, 0.1));
    });

    test('封面越大越靠里、条越高越靠外；塞不进安全圆就贴边', () {
      final small = miniCoverInset(height: 50, coverSize: 28);
      final big = miniCoverInset(height: 50, coverSize: 36);
      expect(big, greaterThan(small));
      expect(
        miniCoverInset(height: 60, coverSize: 32),
        lessThan(miniCoverInset(height: 50, coverSize: 32)),
      );
      expect(miniCoverInset(height: 50, coverSize: 49), 0);
    });
  });
}
