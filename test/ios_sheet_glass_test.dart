import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/liquid_glass.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/ios/sheet.dart';

/// 抽屉的材质分岔（Issue #7 之后只剩两条）：
/// - 默认铺半透明毛玻璃（BackdropFilter），底衬不透明度随透明度参数联动；
/// - 「减少动态效果」与系统高对比度退回不透明纸面（零模糊）。
///
/// 顺带守住一条 Flutter 断言：`BorderRadius` 只能配**均匀** Border ——
/// 顶边柔光若写成 `Border(top: ...)` + `borderRadius`，pump 就会炸。
void main() {
  setUp(() => kGlassTransparency = kDefaultGlassTransparency);
  tearDown(() => kGlassTransparency = kDefaultGlassTransparency);

  Widget host(
    Widget child, {
    bool reduceMotion = false,
    bool highContrast = false,
  }) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(
        disableAnimations: reduceMotion,
        highContrast: highContrast,
      ),
      child: Scaffold(body: child),
    ),
  );

  Future<void> pumpPlate(
    WidgetTester tester, {
    double? transparency,
    bool dark = true,
    bool? translucent,
    bool reduceMotion = false,
    bool highContrast = false,
  }) async {
    if (transparency != null) kGlassTransparency = transparency;
    await tester.pumpWidget(
      host(
        IosSheetPlate(
          dark: dark,
          translucent: translucent,
          child: const SizedBox(height: 120, width: 300),
        ),
        reduceMotion: reduceMotion,
        highContrast: highContrast,
      ),
    );
    await tester.pump();
  }

  testWidgets('默认：铺 26dp 模糊的毛玻璃', (tester) async {
    await pumpPlate(tester);

    expect(find.byType(BackdropFilter), findsOneWidget);
    final blur = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
    expect(blur.filter, isA<ImageFilter>());
    expect(tester.takeException(), isNull);
  });

  testWidgets('透明度拉满：仍然是毛玻璃，只是底衬更薄', (tester) async {
    await pumpPlate(tester, transparency: 1.0);
    expect(find.byType(BackdropFilter), findsOneWidget);

    final box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(IosSheetPlate),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    final colors = (box.decoration as BoxDecoration).gradient!.colors;
    // 深色区间 0.58..0.80：拉到最清透时用下界。
    expect(colors.first.a, closeTo(0.58, 0.001));
    expect(colors.last.a, closeTo(0.62, 0.001));
  });

  testWidgets('系统高对比度：零 BackdropFilter，退回不透明纸面', (tester) async {
    await pumpPlate(tester, highContrast: true);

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
      reason: '高对比度必须还是原来那张完全不透明的渐变',
    );
  });

  testWidgets('减少动态效果：也不铺模糊', (tester) async {
    await pumpPlate(tester, reduceMotion: true);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('显式 translucent:false 可覆盖默认', (tester) async {
    await pumpPlate(tester, translucent: false);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('玻璃态底面是半透明渐变，且随透明度联动', (tester) async {
    DecoratedBox boxOf(WidgetTester tester) => tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(IosSheetPlate),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );

    // 默认 0.40：深色 0.72→0.58 之间取 0.664 / 0.80→0.62 之间取 0.728。
    await pumpPlate(tester, dark: true);
    var colors = (boxOf(tester).decoration as BoxDecoration).gradient!.colors;
    expect(colors.first.a, closeTo(0.664, 0.001));
    expect(colors.last.a, closeTo(0.728, 0.001));

    // 浅色同理：0.78→0.68 / 0.88→0.72。
    await pumpPlate(tester, dark: false);
    colors = (boxOf(tester).decoration as BoxDecoration).gradient!.colors;
    expect(colors.first.a, closeTo(0.74, 0.001));
    expect(colors.last.a, closeTo(0.816, 0.001));

    // 拉到 0（最厚实）时回到两段区间上界。
    await pumpPlate(tester, dark: true, transparency: 0.0);
    colors = (boxOf(tester).decoration as BoxDecoration).gradient!.colors;
    expect(colors.first.a, closeTo(0.72, 0.001));
    expect(colors.last.a, closeTo(0.80, 0.001));
  });

  testWidgets('抽屉里的分组卡自动换成柔和半透明叠层', (tester) async {
    await pumpPlate(tester, transparency: kDefaultGlassTransparency);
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

  testWidgets('不透明档里的分组卡保持 MeiloSkin.card', (tester) async {
    await pumpPlate(tester, translucent: false);
    await tester.pumpWidget(
      host(
        IosSheetPlate(
          dark: true,
          translucent: false,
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
