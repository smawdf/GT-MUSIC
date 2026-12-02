import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/liquid_glass.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/ios/sheet.dart';

/// 抽屉的材质分岔：liquid / frosted 铺半透明毛玻璃（BackdropFilter），
/// solid 与「减少动态效果」退回不透明纸面（零模糊）。
///
/// 顺带守住一条 Flutter 断言：`BorderRadius` 只能配**均匀** Border ——
/// 顶边柔光若写成 `Border(top: ...)` + `borderRadius`，pump 就会炸。
void main() {
  setUp(() => kNavBarMaterial = NavBarMaterial.liquid);
  tearDown(() => kNavBarMaterial = NavBarMaterial.liquid);

  Widget host(Widget child, {bool reduceMotion = false}) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Scaffold(body: child),
    ),
  );

  Future<void> pumpPlate(
    WidgetTester tester, {
    NavBarMaterial material = NavBarMaterial.liquid,
    bool dark = true,
    bool? translucent,
    bool reduceMotion = false,
  }) async {
    kNavBarMaterial = material;
    await tester.pumpWidget(
      host(
        IosSheetPlate(
          dark: dark,
          translucent: translucent,
          child: const SizedBox(height: 120, width: 300),
        ),
        reduceMotion: reduceMotion,
      ),
    );
    await tester.pump();
  }

  testWidgets('liquid：铺 26dp 模糊的毛玻璃', (tester) async {
    await pumpPlate(tester);

    expect(find.byType(BackdropFilter), findsOneWidget);
    final blur = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
    expect(blur.filter, isA<ImageFilter>());
    expect(tester.takeException(), isNull);
  });

  testWidgets('frosted：同样铺毛玻璃', (tester) async {
    await pumpPlate(tester, material: NavBarMaterial.frosted);
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('solid：零 BackdropFilter，退回不透明纸面', (tester) async {
    await pumpPlate(tester, material: NavBarMaterial.solid);

    expect(find.byType(BackdropFilter), findsNothing);
    final box = tester.widget<DecoratedBox>(
      find.descendant(
        of: find.byType(IosSheetPlate),
        matching: find.byType(DecoratedBox),
      ),
    );
    final gradient = (box.decoration as BoxDecoration).gradient!;
    expect(
      gradient.colors,
      IosSheetPlate.colorsFor(true),
      reason: '纯色档必须还是原来那张完全不透明的渐变',
    );
  });

  testWidgets('减少动态效果：即便选了 liquid 也不铺模糊', (tester) async {
    await pumpPlate(tester, reduceMotion: true);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('显式 translucent:false 可覆盖材质档', (tester) async {
    await pumpPlate(tester, translucent: false);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('玻璃态底面是半透明渐变，纯色态不透明', (tester) async {
    await pumpPlate(tester, dark: true);
    var box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(IosSheetPlate),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    var colors = (box.decoration as BoxDecoration).gradient!.colors;
    expect(colors.first.a, closeTo(0.72, 0.001));
    expect(colors.last.a, closeTo(0.80, 0.001));

    await pumpPlate(tester, dark: false);
    box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(IosSheetPlate),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    colors = (box.decoration as BoxDecoration).gradient!.colors;
    expect(colors.first.a, closeTo(0.78, 0.001));
    expect(colors.last.a, closeTo(0.84, 0.001));
  });

  testWidgets('抽屉里的分组卡自动换成柔和半透明叠层', (tester) async {
    kNavBarMaterial = NavBarMaterial.liquid;
    await tester.pumpWidget(
      host(
        IosSheetPlate(
          dark: true,
          child: IosGroupedCard(
            dark: true,
            children: const [SizedBox(height: 52)],
          ),
        ),
      ),
    );
    await tester.pump();

    final card = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(IosGroupedCard),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    expect(
      (card.decoration as BoxDecoration).color,
      Colors.white.withValues(alpha: 0.085),
      reason: '玻璃态下不该再是一块不透明卡面，否则封面流光透不上来',
    );
  });

  testWidgets('纯色档里的分组卡保持 MeiloSkin.card', (tester) async {
    kNavBarMaterial = NavBarMaterial.solid;
    await tester.pumpWidget(
      host(
        IosSheetPlate(
          dark: true,
          child: IosGroupedCard(
            dark: true,
            children: const [SizedBox(height: 52)],
          ),
        ),
      ),
    );
    await tester.pump();

    final card = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(IosGroupedCard),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    expect((card.decoration as BoxDecoration).color, MeiloSkin.card(true));
  });
}
