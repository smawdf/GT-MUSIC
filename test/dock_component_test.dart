import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/dock_compact.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/ui/meilo_dock.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// 底栏已换成库的 [GlassTabBar.minimizable]（2026-11-05 用户要求）：
/// 只验三条对外契约 —— 组件真的在、点格提交序号、点搜索圆交回宿主、
/// 紧凑进度把行高收到 50（与播放条同高）。动效本身归库管，这里不重复测它的弹簧。
void main() {
  const tabs = <MeiloDockTab>[
    MeiloDockTab(icon: Icons.home_outlined, label: '首页'),
    MeiloDockTab(icon: Icons.explore, label: '发现'),
    MeiloDockTab(icon: Icons.library_music, label: '书库'),
    MeiloDockTab(icon: Icons.settings_outlined, label: '设置'),
  ];

  Future<void> pumpDock(
    WidgetTester tester, {
    int index = 0,
    ValueListenable<double>? morph,
    ValueChanged<int>? onSelected,
    VoidCallback? onSearch,
    VoidCallback? onExpand,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: MeiloDock(
                index: index,
                dark: false,
                tabs: tabs,
                morph: morph ?? const AlwaysStoppedAnimation<double>(0),
                onSelected: onSelected ?? (_) {},
                onSearch: onSearch ?? () {},
                onExpand: onExpand,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('底栏由库组件承载，四格标签都在', (tester) async {
    await pumpDock(tester);
    expect(find.byType(GlassTabBar), findsOneWidget);
    // 选中那一格有「未选中/选中」两层 Text 叠着做交叉淡入，所以至少一枚。
    for (final tab in tabs) {
      expect(find.text(tab.label), findsAtLeastNWidgets(1));
    }
  });

  testWidgets('点第三格提交 2', (tester) async {
    final picked = <int>[];
    await pumpDock(tester, onSelected: picked.add);
    await tester.tap(find.text('书库'));
    await tester.pumpAndSettle();
    expect(picked, <int>[2]);
  });

  testWidgets('点搜索圆交回宿主', (tester) async {
    var searched = 0;
    await pumpDock(tester, onSearch: () => searched++);
    // P1-5 之后全场只剩**一枚**搜索圆：展开态与紧凑态共用它（钉在 right: 0，
    // 直径随形态 60 → 50 插值）。库那颗尾随药丸只留下来占位，字形已藏掉，
    // 所以这里按 key 点这唯一一枚 —— 按图标找会命中被它压住的隐藏字形。
    await tester.tap(find.byKey(const Key('dock-lightweight-search')));
    await tester.pumpAndSettle();
    expect(searched, 1);
  });

  testWidgets('紧凑进度 1 时行高收到 50（与播放条同高）', (tester) async {
    final morph = ValueNotifier<double>(0);
    addTearDown(morph.dispose);
    await pumpDock(tester, morph: morph);
    expect(tester.getSize(find.byType(MeiloDock)).height, MeiloSkin.dockHeight);

    morph.value = 1;
    await tester.pumpAndSettle();
    // 2026-11-23 YG：「合并也变成 50吧，就是导航栏缩小成和播放条一样高的」。
    // 行高跟着 morph 收到 kDockCompactDiameter，与迷你条同高。
    expect(
      tester.getSize(find.byType(MeiloDock)).height,
      kDockCompactDiameter,
    );
    expect(kDockCompactDiameter, MeiloSkin.dockMiniHeight);
    expect(find.byType(GlassTabBar), findsOneWidget);
  });

  testWidgets('紧凑态用自己的圆（50）：点选中圆展开、点搜索圆进搜索', (tester) async {
    final morph = ValueNotifier<double>(1);
    addTearDown(morph.dispose);
    var expanded = 0;
    var searched = 0;
    await pumpDock(
      tester,
      morph: morph,
      onExpand: () => expanded++,
      onSearch: () => searched++,
    );
    // 两颗圆都是常驻挂载的（展开态 opacity 0、IgnorePointer）。
    expect(find.byKey(const Key('dock-compact-tab')), findsOneWidget);
    expect(find.byKey(const Key('dock-compact-search')), findsOneWidget);
    // 尺寸 = 迷你条高（50），合并后一行三件同高。
    expect(tester.getSize(find.byKey(const Key('dock-compact-tab'))).width, 50);
    await tester.tap(find.byKey(const Key('dock-compact-tab')));
    await tester.pump();
    expect(expanded, 1);
    await tester.tap(find.byKey(const Key('dock-compact-search')));
    await tester.pump();
    expect(searched, 1);
  });
}
