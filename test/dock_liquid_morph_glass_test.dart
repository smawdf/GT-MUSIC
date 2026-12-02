import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/dock_compact.dart';
import 'package:gt_listen/core/liquid_glass.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/meilo_dock.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// Task 45: 连续液态形变（零白闪）+ Apple iOS 26 `.regular` 光学标定。
///
/// 四组断言：
/// 1. 交叉淡入淡出曲线端点 + 中点重叠（玻璃 presence 从不为零）；
/// 2. 水平收缩 / 圆绽放曲线（含 reduced-motion 恒 1.0）；
/// 3. MeiloDock 在 morph=0/0.5/1 全量挂载、收缩可见、50dp 尺寸、零异常；
/// 4. kNavGlassLight / kNavGlassDark 的 .regular 光学数值。
void main() {
  group('交叉淡入淡出曲线（零白闪的核心保证）', () {
    test('dockBarFadeOpacity 端点与越界夹住', () {
      expect(dockBarFadeOpacity(-1), 1.0);
      expect(dockBarFadeOpacity(0), 1.0);
      expect(dockBarFadeOpacity(0.12), 1.0);
      expect(dockBarFadeOpacity(0.68), 0.0);
      expect(dockBarFadeOpacity(1), 0.0);
      expect(dockBarFadeOpacity(2), 0.0);
    });

    test('dockCompactCircleOpacity 端点与越界夹住', () {
      expect(dockCompactCircleOpacity(-1), 0.0);
      expect(dockCompactCircleOpacity(0), 0.0);
      expect(dockCompactCircleOpacity(0.32), 0.0);
      expect(dockCompactCircleOpacity(0.82), 1.0);
      expect(dockCompactCircleOpacity(1), 1.0);
      expect(dockCompactCircleOpacity(2), 1.0);
    });

    test('中点 p=0.5 两层玻璃同时在场，总可见度 >= 0.6', () {
      final bar = dockBarFadeOpacity(0.5);
      final circle = dockCompactCircleOpacity(0.5);
      expect(bar, greaterThan(0));
      expect(circle, greaterThan(0));
      expect(bar + circle, greaterThanOrEqualTo(0.6));
    });

    test('重叠区间 [0.32, 0.68] 全程玻璃 presence 不为零', () {
      for (var p = 0.32; p <= 0.6801; p += 0.02) {
        final sum = dockBarFadeOpacity(p) + dockCompactCircleOpacity(p);
        expect(sum, greaterThan(0.5), reason: 'p=$p 的总可见度太低: $sum');
      }
    });
  });

  group('形变缩放曲线', () {
    test('dockBarMorphScaleX：1.0 → 0.64，中点 < 0.9', () {
      expect(dockBarMorphScaleX(0), closeTo(1.0, 1e-9));
      expect(dockBarMorphScaleX(0.5), lessThan(0.9));
      expect(dockBarMorphScaleX(1), closeTo(0.64, 1e-9));
    });

    test('dockBarMorphScaleX 越界夹住 + reduced 恒 1.0', () {
      expect(dockBarMorphScaleX(-1), closeTo(1.0, 1e-9));
      expect(dockBarMorphScaleX(2), closeTo(0.64, 1e-9));
      for (final p in <double>[0, 0.3, 0.5, 1]) {
        expect(dockBarMorphScaleX(p, reduced: true), 1.0);
      }
    });

    test('dockCompactCircleScale：0.84 → 1.0，p=1 精确 1.0', () {
      expect(dockCompactCircleScale(0), closeTo(0.84, 1e-9));
      expect(dockCompactCircleScale(0.25), closeTo(0.84, 1e-9));
      expect(dockCompactCircleScale(1), closeTo(1.0, 1e-9));
      // 单调不减。
      expect(dockCompactCircleScale(0.6), greaterThan(0.84));
      expect(dockCompactCircleScale(0.6), lessThan(1.0));
    });

    test('dockCompactCircleScale 越界夹住 + reduced 恒 1.0', () {
      expect(dockCompactCircleScale(-1), closeTo(0.84, 1e-9));
      expect(dockCompactCircleScale(2), closeTo(1.0, 1e-9));
      for (final p in <double>[0, 0.3, 0.5, 1]) {
        expect(dockCompactCircleScale(p, reduced: true), 1.0);
      }
    });
  });

  group('MeiloDock 液态形变 widget 契约', () {
    const tabs = <MeiloDockTab>[
      MeiloDockTab(
        icon: AppIcons.navHome,
        activeIcon: AppIcons.navHomeFilled,
        label: '首页',
      ),
      MeiloDockTab(
        icon: AppIcons.navDiscover,
        activeIcon: AppIcons.navDiscoverFilled,
        label: '发现',
      ),
      MeiloDockTab(
        icon: AppIcons.navLibrary,
        activeIcon: AppIcons.navLibraryFilled,
        label: '书库',
      ),
      MeiloDockTab(
        icon: AppIcons.navSettings,
        activeIcon: AppIcons.navSettingsFilled,
        label: '设置',
      ),
    ];

    Widget host(ValueListenable<double> morph) {
      return MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: MeiloDock(
                index: 0,
                dark: false,
                tabs: tabs,
                morph: morph,
                onSelected: (_) {},
                onSearch: () {},
                onExpand: () {},
              ),
            ),
          ),
        ),
      );
    }

    Future<void> pumpAt(WidgetTester tester, double morph) async {
      await tester.pumpWidget(host(AlwaysStoppedAnimation<double>(morph)));
      await tester.pumpAndSettle();
    }

    testWidgets('morph=0：展开态四格条在场，紧凑圆常驻挂载但透明', (tester) async {
      await pumpAt(tester, 0);
      expect(tester.takeException(), isNull);
      expect(find.byType(GlassTabBar), findsOneWidget);

      final bar = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
      expect(bar.isSearchActive, isFalse,
          reason: '库收起分支永远不能启用，否则首帧白闪');

      expect(find.byKey(const Key('dock-bar-morph-scale')), findsOneWidget);
      final transform = tester.widget<Transform>(
        find.byKey(const Key('dock-bar-morph-scale')),
      );
      expect(transform.transform[0], closeTo(1.0, 1e-9));

      expect(find.byKey(const Key('dock-compact-tab')), findsOneWidget);
      expect(find.byKey(const Key('dock-compact-search')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('dock-compact-tab'))).width,
        kDockCompactDiameter,
      );
    });

    testWidgets('morph=0.5：条体水平收缩，两态玻璃同时在场', (tester) async {
      await pumpAt(tester, 0.5);
      expect(tester.takeException(), isNull);

      final transform = tester.widget<Transform>(
        find.byKey(const Key('dock-bar-morph-scale')),
      );
      expect(
        transform.transform[0],
        closeTo(dockBarMorphScaleX(0.5), 1e-6),
        reason: '中点必须朝左收缩',
      );
      expect(transform.transform[0], lessThan(0.9));

      // 中点两层都不为 0 —— 玻璃连续性。
      expect(dockBarFadeOpacity(0.5), greaterThan(0));
      expect(dockCompactCircleOpacity(0.5), greaterThan(0));

      // GlassTabBar 始终 mounted（minimized 恒 false）。
      expect(find.byType(GlassTabBar), findsOneWidget);
      expect(
        tester.widget<GlassTabBar>(find.byType(GlassTabBar)).isSearchActive,
        isFalse,
      );
      expect(find.byKey(const Key('dock-compact-tab')), findsOneWidget);
      expect(find.byKey(const Key('dock-compact-search')), findsOneWidget);
    });

    testWidgets('morph=1：紧凑圆精确 50dp，条体仍在场（minimized:false）', (tester) async {
      await pumpAt(tester, 1);
      expect(tester.takeException(), isNull);

      expect(find.byType(GlassTabBar), findsOneWidget);
      expect(
        tester.widget<GlassTabBar>(find.byType(GlassTabBar)).isSearchActive,
        isFalse,
      );

      expect(find.byKey(const Key('dock-compact-tab')), findsOneWidget);
      expect(find.byKey(const Key('dock-compact-search')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('dock-compact-tab'))).width,
        kDockCompactDiameter,
      );
      expect(
        tester.getSize(find.byKey(const Key('dock-compact-search'))).width,
        kDockCompactDiameter,
      );
      expect(kDockCompactDiameter, 50);

      // p=1 时圆绽放缩放精确 1.0（Transform 不改布局尺寸，getSize 仍为 50）。
      expect(dockCompactCircleScale(1.0), closeTo(1.0, 1e-9));
      final circleTransforms = tester.widgetList<Transform>(
        find.descendant(
          of: find.byKey(const Key('dock-compact-tab')),
          matching: find.byType(Transform),
        ),
      );
      for (final t in circleTransforms) {
        expect(t.transform[0], closeTo(1.0, 1e-9));
      }
    });
  });

  group('Apple iOS 26 .regular 光学标定（liquid_glass.dart）', () {
    test('kNavGlassLight 的 .regular 数值', () {
      expect(kNavGlassLight.frostOpacity, 0.64);
      expect(kNavGlassLight.thickness, 34);
      expect(kNavGlassLight.refractiveIndex, 1.32);
      expect(kNavGlassLight.lightIntensity, 0.18);
      expect(kNavGlassLight.fresnelStrength, 0.18);
      expect(kNavGlassLight.chromaticAberration, 0.008);
      expect(kNavGlassLight.edgeAbsorption, 0.05);
      expect(kNavGlassLight.rimLight, 1.45);
      // 不变量：库基线成分保持不变。
      expect(kNavGlassLight.blur, 0.6);
      expect(kNavGlassLight.frost, 14);
      expect(kNavGlassLight.lensModel, GlassLensModel.spherical);
      expect(kNavGlassLight.glassColor, kNavGlassLightTint);
      expect(kNavGlassLight.rimShade, 1);
      expect(kNavGlassLight.shadow, isNotEmpty);
      expect(kNavGlassLight.saturation, 2.1);
      expect(kNavGlassLight.blurWeight, 0.8);
      expect(kNavGlassLight.frostClamp, 0.4);
      expect(kNavGlassLight.frostWeight, 2.0);
    });

    test('kNavGlassDark 的 .regular 数值', () {
      expect(kNavGlassDark.frostOpacity, 0.74);
      expect(kNavGlassDark.thickness, 34);
      expect(kNavGlassDark.refractiveIndex, 1.32);
      expect(kNavGlassDark.lightIntensity, 0.16);
      expect(kNavGlassDark.fresnelStrength, 0.15);
      expect(kNavGlassDark.chromaticAberration, 0.008);
      expect(kNavGlassDark.edgeAbsorption, 0.05);
      expect(kNavGlassDark.rimLight, 1.55);
      // 不变量。
      expect(kNavGlassDark.blur, 0.6);
      expect(kNavGlassDark.frost, 14);
      expect(kNavGlassDark.lensModel, GlassLensModel.spherical);
      expect(kNavGlassDark.glassColor, kNavGlassDarkTint);
      expect(kNavGlassDark.rimShade, 1);
      expect(kNavGlassDark.bodyShade, 0.28);
      expect(kNavGlassDark.shadowElevation, 8);
      expect(kNavGlassDark.saturation, 1.4);
      expect(kNavGlassDark.blurWeight, 2.5);
      expect(kNavGlassDark.frostClamp, -0.45);
      expect(kNavGlassDark.frostWeight, 0.5);
    });
  });
}
