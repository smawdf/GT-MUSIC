import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/core/nav_glass_shell.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/meilo_dock.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 底栏和迷你播放条必须是**同一种玻璃**（m21498），而且这层玻璃必须由
/// `GlassContainer` + `LiquidGlassSettings` 出（m66086 用户口径：能用组件
/// 就用组件，参数照 MeiloX 抄）。
///
/// 以前这组测试盯的是自绘的三层材质（GlassFillLayer / NavInnerShadow /
/// NavEdgeHighlight）—— 那三层每帧都要重抓底图，形变期 35–43ms/帧。现在材质
/// 全部收进 settings，测试也跟着改成盯参数：谁再往这块面上手写一层混合模式，
/// 立刻红。
void main() {
  Widget host(Widget child, {Size size = const Size(390, 120)}) {
    return LiquidGlassWidgets.wrap(
      theme: const GlassThemeData(
        light: GlassThemeVariant.minimal,
        dark: GlassThemeVariant.minimal,
      ),
      child: MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('壳只有一颗 GlassContainer，材质参数与壁纸项目 CozyGlassDock 对齐', (
    tester,
  ) async {
    for (final dark in <bool>[false, true]) {
      await tester.pumpWidget(
        host(
          navGlassShell(
            dark: dark,
            settings: dark ? kNavGlassDark : kNavGlassLight,
            radius: BorderRadius.circular(30),
            child: const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();

      final containers = tester.widgetList<GlassContainer>(
        find.byType(GlassContainer),
      );
      expect(containers, hasLength(1));
      final settings = containers.single.settings!;

      // 背板：库自带 ios27Light / ios27Dark 预设（liquid_glass_widgets 1.16.1
      // engine/liquid_glass_settings.dart:243-291）为底，再开四件光学成分
      // （雾面 / 折射带 / 边高光菲涅尔 / 色散与投影）——见 liquid_glass.dart 配方注释。
      // Issue #2：blur=0 让 shader 跳过每帧 45-tap 额外高斯循环。
      expect(settings.blur, 0.0);
      expect(settings.blurWeight, dark ? 2.5 : 0.8);
      expect(settings.saturation, dark ? 1.4 : 2.1);
      expect(settings.frost, 14);
      // Apple iOS 26 .regular 光学标定：雾面更细、折射带更薄、色散更轻。
      expect(settings.frostOpacity, dark ? 0.74 : 0.64);
      expect(settings.frostClamp, dark ? -0.45 : 0.4);
      expect(settings.frostWeight, dark ? 0.5 : 2.0);
      // 透镜：34dp 安静折射带、n 1.32，spherical 精确 Snell 出柔亮折带。
      expect(settings.thickness, 34);
      expect(settings.refractiveIndex, 1.32);
      expect(settings.lensModel, GlassLensModel.spherical);
      expect(settings.chromaticAberration, 0.008);
      expect(settings.lightIntensity, dark ? 0.16 : 0.18);
      expect(settings.fresnelStrength, dark ? 0.15 : 0.18);
      expect(settings.edgeAbsorption, 0.05);
      expect(settings.rimShade, 1);
      expect(settings.rimLight, dark ? 1.55 : 1.45);
      // 容器色：浅 0x87F7F4F1（品牌暖白 α0.53）/ 深 0x1FFFFFFF（12% 白薄膜）。
      // 断言直接引用配方常量，避免以后调 α 时测试跟着漂。
      expect(
        settings.glassColor,
        dark ? kNavGlassDarkTint : kNavGlassLightTint,
      );
      // 组件路径用库默认 adaptive（clear 是自采样那套的配套值）。
      expect(settings.bodyMode, GlassBodyMode.adaptive);
      // 投影：浅色用两层柔影（18/8dp + 4/2dp）；深色靠 shadowElevation:8 + bodyShade。
      final shadows = settings.shadow;
      if (dark) {
        expect(settings.shadowElevation, 8);
        expect(settings.bodyShade, 0.28);
      } else {
        expect(shadows, hasLength(2));
        expect(shadows!.first.offset, const Offset(0, 8));
        expect(shadows.first.blurRadius, 18);
        expect(shadows.last.blurRadius, 4);
      }
    }
  });

  testWidgets('形变途中换成 flat：没有玻璃、也没有叠色层', (tester) async {
    await tester.pumpWidget(
      host(
        navGlassShell(
          dark: false,
          settings: kNavGlassLight,
          radius: BorderRadius.circular(30),
          flat: navGlassFlat(0.5),
          child: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(FlatNavSurface), findsOneWidget);
    expect(find.byType(GlassContainer), findsNothing);
  });

  // m03599：底栏收/展时胶囊「先闪一帧白色透明」。
  //
  // 根因是 BoxDecoration 的坑：只要 gradient 非空，color 会被整条忽略。
  // 早先 FlatNavSurface 把 85% 白的厚底子和渐变写在同一个 decoration 上，
  // 底子从来没画出来，形变期这块面只剩一层薄纱 → 底下的页面直接透进胶囊。
  // 这里直接量像素：一块纯红底上盖 flat 面，中心必须是接近白（厚底子在），
  // 而不是红的（透底）。
  testWidgets('形变途中的平铺面真的画出厚底子（gradient 不吃掉 color）', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 120,
              height: 44,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  const ColoredBox(color: Color(0xFFFF0000)),
                  FlatNavSurface(radius: BorderRadius.circular(22)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await tester.runAsync(boundary.toImage);
    final bytes = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    final data = bytes!.buffer.asUint8List();
    // 取中心像素（渐变中段，深色档更暗，浅色档接近 0xD9F8F8FA）。
    final i = ((20 * image!.width) + image.width ~/ 2) * 4;
    final r = data[i], g = data[i + 1], b = data[i + 2];
    expect(r, greaterThan(180), reason: '红色透底说明厚底子没画出来：($r,$g,$b)');
    expect(b, greaterThan(180), reason: '红色透底说明厚底子没画出来：($r,$g,$b)');
    // 但也不能是纯白：那说明渐变层丢了。
    expect(g, lessThan(255));
  });

  testWidgets('迷你条与底栏走同一份材质', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState()
      ..history.add(
        HistoryEntry(
          id: 'b1',
          sourceId: 'kwts',
          remoteId: '1',
          title: '乱世枭雄',
          artist: '单田芳',
          cover: '',
          total: 300,
          ep: 7,
          atMillis: DateTime.now().millisecondsSinceEpoch,
        ),
      )
      ..bookId = 'b1'
      ..epIndex = 7;

    await tester.pumpWidget(
      host(
        MiniPlayerCapsule(
          state: state,
          bookId: 'b1',
          onOpen: () {},
          onToggle: () {},
          onNext: () {},
        ),
      ),
    );
    await tester.pump();
    final mini = tester
        .widgetList<GlassContainer>(find.byType(GlassContainer))
        .single
        .settings!;

    await tester.pumpWidget(
      host(
        MeiloDock(
          index: 0,
          dark: false,
          tabs: const <MeiloDockTab>[
            MeiloDockTab(icon: Icons.home_rounded, label: '首页'),
            MeiloDockTab(icon: Icons.explore_rounded, label: '发现'),
          ],
          onSelected: (_) {},
          onSearch: () {},
        ),
      ),
    );
    await tester.pump();
    // 底栏已换成库的 GlassTabBar（2026-11-05）：材质从组件自己的 settings
    // 取，不再经过 GlassContainer。
    final dock = tester.widget<GlassTabBar>(find.byType(GlassTabBar)).settings!;

    // 两条材质必须是同一档：谁给某一边单开一套参数，这里就对不上。
    expect(dock.glassColor, mini.glassColor);
    expect(dock.blur, mini.blur);
    expect(dock.thickness, mini.thickness);
    expect(dock.rimShade, mini.rimShade);
    expect(MeiloSkin.dockHeight, greaterThan(0));
  });
}
