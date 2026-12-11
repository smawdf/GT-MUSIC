import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/meilo_type.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/ios/nav.dart';
import 'package:gt_listen/ui/ios/search_field.dart';
import 'package:gt_listen/ui/search.dart';
import 'package:gt_listen/ui/surface.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<void> pumpSearch(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: SearchView(
            state: AppState(),
            palette: CoverPalette.fallback,
            onOpenBook: (id) async {},
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('搜索页迁到 iOS 骨架：顶栏 pin + 大标题 + 单个搜索框', (tester) async {
    await pumpSearch(tester);

    // 顶栏走 SliverPersistentHeader，大标题用 MeiloType.largeTitle。
    expect(find.byType(SliverPersistentHeader), findsOneWidget);
    expect(find.byType(IosLargeTitle), findsOneWidget);
    expect(find.byType(IosTopBar), findsOneWidget);
    final title = tester.widget<Text>(find.text('搜索'));
    expect(title.style?.fontSize, MeiloType.largeTitle(0).fontSize);

    // 全页只有一个 CupertinoTextField（浮动 Dock 里 IosSearchField 内部那个），
    // 且初始不自动弹键盘 —— 浏览落地态。
    expect(find.byType(IosSearchField), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsOneWidget);
    final field = tester.widget<CupertinoTextField>(find.byType(CupertinoTextField));
    expect(field.autofocus, isFalse);

    // 浏览态摆的是分类网格（其中含 SurfaceChip 分类格），不是横滑药丸条；
    // 聚焦后的横滑分类药丸条单独在下方一测覆盖。
    expect(find.byType(FlatListRow), findsNothing);
    expect(IosKit.rowHeight, 52);
  });

  testWidgets('聚焦后摆横滑分类药丸（SurfaceChip）', (tester) async {
    await pumpSearch(tester);
    await tester.tap(find.byType(CupertinoTextField));
    await tester.pumpAndSettle();
    expect(find.byType(SurfaceChip), findsWidgets);
  });
}
