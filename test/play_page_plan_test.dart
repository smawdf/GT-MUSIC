import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';

/// 手机分辨率自适应：一套比例，多种分辨率（16:9 / 19.5:9 / 20:9 / 小屏）。
void main() {
  const sizes = <Size>[
    Size(360, 640), // 16:9 老机型 / 雷电默认
    Size(320, 568), // iPhone SE 一代那种小屏
    Size(393, 852), // Pixel 7 / 小米 13 一档
    Size(400, 869), // 用户机 1200x2608 @480dpi
  ];

  for (final size in sizes) {
    final name = '${size.width.toInt()}x${size.height.toInt()}';

    test('$name：封面恒定占可用宽 85.5%', () {
      final plan = AmLayout.playPlan(size);
      expect(plan.side / size.width, closeTo(0.855, 0.02));
      expect(plan.hPad, closeTo((size.width - plan.side) / 2, 0.001));
      expect(plan.side, greaterThan(0));
    });

    test('$name：控制区缩放后底边正好贴屏底', () {
      final plan = AmLayout.playPlan(size);
      expect(
        plan.controlsTop + plan.controlsHeight * plan.controlsScale,
        closeTo(size.height, 0.001),
      );
      expect(plan.controlsScale, inInclusiveRange(0.80, 1.0));
      expect(plan.artBottom, closeTo(plan.controlsTop - plan.coverGap, 0.001));
    });

    test('$name：封面不越上沿、不压控制区', () {
      final plan = AmLayout.playPlan(size);
      final artTop = plan.artBottom - plan.side;
      expect(artTop, greaterThanOrEqualTo(plan.topLimit - 0.001));
      expect(plan.artBottom, lessThanOrEqualTo(plan.controlsTop));
    });
  }

  test('屏越宽封面越大（同一套比例，不是各自拍脑袋）', () {
    final a = AmLayout.playPlan(const Size(360, 640));
    final b = AmLayout.playPlan(const Size(400, 869));
    expect(b.side, greaterThan(a.side));
    expect(b.side / 400, closeTo(a.side / 360, 0.02));
  });

  test('进度条轨道顶 = 控制区顶 + 歌名块 + 缝（按缩放折算）', () {
    final plan = AmLayout.playPlan(const Size(360, 640));
    expect(
      plan.progressTop,
      closeTo(
        plan.controlsTop +
            (AmLayout.titleBlockHeight + AmLayout.infoToProgress) *
                plan.controlsScale,
        0.001,
      ),
    );
  });
}
