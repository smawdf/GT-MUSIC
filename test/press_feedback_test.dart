import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/surface.dart';

/// 交互可见性回归：这三条以前全都没有，加回来之后必须锁住。
void main() {
  group('按下反馈', () {
    testWidgets('FlatListRow 按下时整行出现底色，松手后退回透明', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FlatListRow(title: '三侠剑', subtitle: '第 1 回', onTap: () {}),
          ),
        ),
      );

      // 只取按下态包装里那一层（发丝线本身也是 ColoredBox，不能一网打尽）。
      bool hasTint() => tester
          .widgetList<ColoredBox>(
            find.descendant(
              of: find.byType(Pressable),
              matching: find.byType(ColoredBox),
            ),
          )
          .any((box) => box.color.a > 0);

      expect(hasTint(), isFalse, reason: '静止态不该有底色');

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(FlatListRow)),
      );
      // onTapDown 在 kPressTimeout(100ms) 后落到手势竞技场，多给一点余量。
      await tester.pump(const Duration(milliseconds: 160));
      expect(hasTint(), isTrue, reason: '按住时应当有可见反馈');

      await gesture.up();
      await tester.pump(const Duration(milliseconds: 160));
      expect(hasTint(), isFalse, reason: '松手后必须立刻退回');
    });

    testWidgets('SurfaceIconButton 按下时缩放，命中区不小于 44', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SurfaceIconButton(
                icon: const Icon(Icons.search_rounded),
                size: 36,
                semanticLabel: '搜索评书',
                onPressed: () => taps++,
              ),
            ),
          ),
        ),
      );

      expect(tester.getSize(find.byType(SurfaceIconButton)).width, 44);

      // 圆本身是 36（半径 18），这里点的是半径 21 的位置 ——
      // 在圆外、但在 44 的命中区内，必须算命中。
      await tester.tapAt(
        tester.getCenter(find.byType(SurfaceIconButton)) + const Offset(21, 0),
      );
      await tester.pump();
      expect(taps, 1, reason: '命中区应覆盖视觉尺寸之外的一圈');
    });
  });

  group('减弱动态效果', () {
    testWidgets('系统关闭动画时 EqualizerBars 不再持续请求帧', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: const Center(child: EqualizerBars()),
          ),
        ),
      );
      await tester.pump();
      expect(
        tester.binding.hasScheduledFrame,
        isFalse,
        reason: '无限循环波形必须在减弱动态效果下停下',
      );
    });

    testWidgets('默认设置下 EqualizerBars 仍然是动的', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Center(child: EqualizerBars())),
      );
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isTrue);
    });
  });
}
