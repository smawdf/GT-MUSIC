// TapPop 的契约：「轻点」也必须有肉眼可见的位移。
// 旧实现把回弹完全交给手指停留时长，快速点击时缩放刚起步就归位，看上去像没动。
// 断言用几何而不是矩阵：缩放以中心为锚，左上角会朝中心收 4%（60px → 2.4px），
// 这是用户在屏幕上真正看到的那件事。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/tap_pop.dart';

const double _side = 60;

Offset _corner(WidgetTester tester) => tester.getTopLeft(
  find
      .descendant(of: find.byType(TapPop), matching: find.byType(SizedBox))
      .first,
);

// MediaQuery 必须放在 MaterialApp **里面**：WidgetsApp 会在根部再插一层
// MediaQuery.fromView，套在外面的 disableAnimations 会被它整个盖掉。
Widget _host({VoidCallback? onTap, bool disableAnimations = false}) =>
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: disableAnimations),
        child: Center(
          child: TapPop(
            onTap: onTap ?? () {},
            child: const SizedBox(width: _side, height: _side),
          ),
        ),
      ),
    );

void main() {
  testWidgets('按住就缩，松手回到原位，onTap 照常触发', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_host(onTap: () => taps++));
    final rest = _corner(tester);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(TapPop)),
    );
    // 先越过手势竞技场的按下判定窗口，再让动画自己走一段
    await tester.pump(const Duration(milliseconds: 110));
    await tester.pump(const Duration(milliseconds: 60));
    expect(
      _corner(tester).dx - rest.dx,
      greaterThan(1.0),
      reason: '按住必须立刻能看到缩小，否则玻璃背景上像按了没反应',
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect((_corner(tester) - rest).distance, lessThan(0.01), reason: '松手要回原位');
    expect(taps, 1);
  });

  testWidgets('系统开了「减少动态效果」：按下立刻缩到位，没有过渡也没有过冲', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(onTap: () => taps++, disableAnimations: true),
    );
    final rest = _corner(tester);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(TapPop)),
    );
    await tester.pump();
    final down = _corner(tester);
    expect(
      (down - rest).distance,
      greaterThan(1.0),
      reason: '按下反馈不能因为无障碍开关而消失，只是不再有过渡过程',
    );

    // 再走 200ms（比 Motion.press + Motion.fast 加起来还长）：位置必须原地不动，
    // 说明缩放在第一帧就到了位，而不是在跑一段动画。
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      (_corner(tester) - rest).distance,
      closeTo((down - rest).distance, 0.01),
    );

    await gesture.up();
    await tester.pump();
    expect(
      (_corner(tester) - rest).distance,
      lessThan(0.01),
      reason: '松手直接回 1，不该有 1.06 那下过冲',
    );
    expect(taps, 1);
  });

  testWidgets('快速点击（按下立刻抬起）也能看到回弹', (tester) async {
    await tester.pumpWidget(_host());
    final rest = _corner(tester);

    await tester.tap(find.byType(TapPop));
    // 处理按下/抬起的回调，再采样过冲段：说明回弹由组件自己驱动，
    // 不靠手指停留 —— 快速点击同样有可见动效。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 55));
    expect(
      _corner(tester).dx,
      lessThan(rest.dx),
      reason: '抬手后应先弹大一点（1.06）再落回 1',
    );

    await tester.pumpAndSettle();
    expect((_corner(tester) - rest).distance, lessThan(0.01));
  });
}
