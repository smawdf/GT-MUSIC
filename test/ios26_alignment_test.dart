import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/motion.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/ios/nav.dart';
import 'package:gt_listen/ui/player_sheet.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

void main() {
  group('Phase 1 · iOS 26 柔边滚动顶栏', () {
    testWidgets('静止态零模糊零遮罩；滚动态启用内层羽化 BackdropFilter 且无外层 ShaderMask 与发丝线', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: IosTopBar(progress: 0.0, title: '首页'),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ShaderMask), findsNothing);
      expect(find.text('首页'), findsNothing);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: IosTopBar(progress: 0.85, title: '首页'),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
      // 不应把 BackdropFilter 包进 ShaderMask（那会建空白 saveLayer 破坏模糊采样）。
      expect(find.byType(ShaderMask), findsNothing);
      expect(
        find.descendant(
          of: find.byType(BackdropFilter),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
      );
      expect(find.text('首页'), findsOneWidget);

      // 不再存在旧版 0.5dp 硬底边发丝线。
      final hairlines = tester
          .widgetList<SizedBox>(find.byType(SizedBox))
          .where((b) => b.height == IosKit.hairline)
          .toList();
      expect(hairlines, isEmpty);
    });

    testWidgets('仅 actions 无 leading：折叠标题与顶栏水平中心误差 <= 2dp', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: IosTopBar(
              progress: 1.0,
              title: '首页',
              actions: <Widget>[
                IosGlassPillButton(
                  width: 38,
                  height: 38,
                  semanticLabel: '账号',
                  child: const Icon(Icons.person),
                ),
              ],
            ),
          ),
        ),
      );
      final barCenter = tester.getCenter(find.byType(IosTopBar)).dx;
      final titleCenter = tester.getCenter(find.text('首页')).dx;
      expect((titleCenter - barCenter).abs(), lessThanOrEqualTo(2.0));
    });

    testWidgets('高对比度无障碍模式退回无模糊渐隐底衬', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(highContrast: true),
            child: Scaffold(
              body: IosTopBar(progress: 1.0, title: '首页'),
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ShaderMask), findsNothing);
      expect(find.text('首页'), findsOneWidget);
    });
  });

  group('Phase 2 · 顶栏悬浮液态玻璃按钮', () {
    testWidgets('IosBackButton 渲染液态玻璃胶囊并正确触发返回回调', (tester) async {
      var tapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: IosBackButton(
                label: '资料库',
                onPressed: () => tapped++,
              ),
            ),
          ),
        ),
      );

      expect(find.byType(IosGlassPillButton), findsOneWidget);
      expect(find.byType(GlassContainer), findsOneWidget);
      expect(find.bySemanticsLabel('返回资料库'), findsOneWidget);

      await tester.tap(find.text('资料库'));
      await tester.pumpAndSettle();
      expect(tapped, 1);
    });
  });

  group('Phase 3 · Apple 物理弹簧与动量落点预测', () {
    test('Motion.spring 响应周期越短刚度越高', () {
      final fast = Motion.spring(response: 0.2, dampingRatio: 1.0);
      final slow = Motion.spring(response: 0.4, dampingRatio: 1.0);
      expect(fast.stiffness, greaterThan(slow.stiffness));
    });

    test('playerDragShouldOpenProjected 按松手惯性投影决定开合', () {
      // 展开态往下轻拖（速度 350 未达 420 硬阈值，但惯性投影跌破 0.78）→ 顺手关闭
      expect(
        playerDragShouldOpenProjected(
          progress: 0.82,
          velocityY: 350,
          lastDeltaY: 4,
          dragSpan: 400,
          startedOpen: true,
        ),
        isFalse,
      );

      // 展开态停手且进度仍在高位 → 保持打开
      expect(
        playerDragShouldOpenProjected(
          progress: 0.82,
          velocityY: 0,
          lastDeltaY: 0,
          dragSpan: 400,
          startedOpen: true,
        ),
        isTrue,
      );

      // 收起态往上轻拂（速度 -320 未达 -420，但惯性投影越过 0.22）→ 顺手展开
      expect(
        playerDragShouldOpenProjected(
          progress: 0.14,
          velocityY: -320,
          lastDeltaY: -3,
          dragSpan: 400,
          startedOpen: false,
        ),
        isTrue,
      );
    });
  });
}
