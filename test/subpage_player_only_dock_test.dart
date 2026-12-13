import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/main.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/ios/nav.dart';
import 'package:gt_listen/ui/ios/search_field.dart';
import 'package:gt_listen/ui/meilo_dock.dart';
import 'package:gt_listen/ui/music_search_view.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'set.lxSeedVersion': 999});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (call) async => call.method == 'setActive' ? true : null,
    );
  });

  Future<void> settle(WidgetTester tester) async {
    // The shell owns ambient/repeating animations, so pumpAndSettle never
    // converges; pump past the 220ms nav-hide and 320ms dock-morph explicitly.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<AppState> pumpShell(WidgetTester tester, {String bookId = ''}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final theme = ThemeController(initialMode: ThemeMode.light);
    final mode = ModeController();
    final state = AppState();
    state.bookId = bookId;
    addTearDown(theme.dispose);
    addTearDown(mode.dispose);
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        child: ModeScope(
          controller: mode,
          child: MaterialApp(
            home: Shell(themeController: theme, testState: state),
          ),
        ),
      ),
    );
    await settle(tester);
    return state;
  }

  void expectDockVisible(WidgetTester tester) {
    expect(find.byType(MeiloDock), findsOneWidget,
        reason: 'top-level tab must show MeiloDock');
  }

  testWidgets('top tab shows dock + capsule; subpage shows full-width capsule only',
      (tester) async {
    await pumpShell(tester, bookId: 'test-book');
    await settle(tester);

    expectDockVisible(tester);
    expect(find.byType(MiniPlayerCapsule), findsOneWidget,
        reason: 'top-level tab with playback must show the mini player');
    final fullWidth = tester.getSize(find.byType(MiniPlayerCapsule)).width;

    tester.widget<MeiloDock>(find.byType(MeiloDock)).onSearch();
    await settle(tester);
    expect(find.byType(MusicSearchView), findsOneWidget);

    expect(find.byType(MeiloDock), findsNothing,
        reason: 'MeiloDock must be Offstage on a subpage');
    expect(find.byType(MiniPlayerCapsule), findsOneWidget,
        reason: 'mini player stays mounted on a subpage');
    expect(tester.getSize(find.byType(MiniPlayerCapsule)).width,
        closeTo(fullWidth, 1.0),
        reason: 'subpage mini player stays full width');
    // iOS 26 Search 层叠：MiniPlayerCapsule 浮在 IosFloatingSearchDock 上方
    // （整个底栏簇上抬 58dp 让位给底部搜索栏），绝不与之重叠。
    // 胶囊底部应贴近搜索栏输入框顶部，只留约 8dp 呼吸缝。
    expect(find.byType(IosFloatingSearchDock), findsOneWidget,
        reason: 'search subpage must show the floating dock');
    // 像素级对齐：搜索胶囊 / 动作键与 MiniPlayerCapsule 共用 MeiloSkin dockSide。
    expect(tester.getTopLeft(find.byType(IosSearchField)).dx,
        closeTo(tester.getTopLeft(find.byType(MiniPlayerCapsule)).dx, 0.5),
        reason: 'search field left edge must align with mini capsule');
    expect(tester.getTopRight(find.byKey(const ValueKey('search-close-btn'))).dx,
        closeTo(tester.getTopRight(find.byType(MiniPlayerCapsule)).dx, 0.5),
        reason: 'action orb right edge must align with mini capsule');
    final searchFieldTopY = tester.getTopLeft(find.byType(IosSearchField)).dy;
    final capsuleBottomY = tester.getBottomLeft(find.byType(MiniPlayerCapsule)).dy;
    expect(capsuleBottomY, lessThanOrEqualTo(searchFieldTopY));
    expect(searchFieldTopY - capsuleBottomY, closeTo(8.0, 1.0),
        reason: 'exact ${MeiloSkin.gapTight}dp gap between capsule and search field');
    expect(tester.getSize(find.byType(IosSearchField)).height, closeTo(50.0, 0.5),
        reason: 'search field must match ${MeiloSkin.dockMiniHeight}dp capsule height');
    expect(tester.widget<IosSearchField>(find.byType(IosSearchField)).glassQuality,
        GlassQuality.premium,
        reason: 'search field glass must match MiniPlayerCapsule / MeiloDock');
    expect(tester.widget<IosGlassPillButton>(
            find.byKey(const ValueKey('search-close-btn'))).quality,
        GlassQuality.premium,
        reason: 'action orb glass must match MiniPlayerCapsule / MeiloDock');

    // 端到端回归：胶囊绝不能吞掉底部 Liquid Glass 搜索栏的点击。
    // 真机手势路径：tap 搜索输入框 → 输入中文 → 文本确实进入 controller。
    await tester.tap(find.byType(CupertinoTextField));
    await tester.pump();
    await tester.enterText(find.byType(CupertinoTextField), '晴天');
    await tester.pump();
    expect(
      tester.widget<CupertinoTextField>(find.byType(CupertinoTextField))
          .controller!.text,
      '晴天',
      reason: 'MiniPlayerCapsule must NEVER swallow taps on the search bar',
    );

    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(MusicSearchView), findsNothing);
    expectDockVisible(tester);
    expect(find.byType(MiniPlayerCapsule), findsOneWidget);
  });

  testWidgets('settings deep subpage hides dock and keeps full-width capsule',
      (tester) async {
    await pumpShell(tester, bookId: 'test-book');
    await settle(tester);

    // 切到第 4 个主 Tab（设置根目录）：仍保留底栏导航。
    tester.widget<MeiloDock>(find.byType(MeiloDock)).onSelected(3);
    await settle(tester);
    expectDockVisible(tester);
    expect(find.byType(MiniPlayerCapsule), findsOneWidget);
    final fullWidth = tester.getSize(find.byType(MiniPlayerCapsule)).width;
    final topTabCapsuleY =
        tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy;

    // 进入设置二级板块：底栏隐藏，只留满宽迷你播放条。
    final entry = find.text('播放与音质');
    expect(entry, findsOneWidget);
    await tester.tap(entry);
    await settle(tester);
    expect(find.byType(MeiloDock), findsNothing,
        reason: 'settings subpage must hide MeiloDock');
    expect(find.byType(MiniPlayerCapsule), findsOneWidget);
    expect(tester.getSize(find.byType(MiniPlayerCapsule)).width,
        closeTo(fullWidth, 1.0));
    // 非搜索子页面：导航栏消失后胶囊仍下移到原底栏位置（>60dp），
    // 与搜索页的「浮在 Dock 上方」是两条不同的布局路径。
    final settingsCapsuleY =
        tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy;
    expect(settingsCapsuleY, greaterThan(topTabCapsuleY + 60.0),
        reason: 'non-search subpage must move mini player down to bottom');

    // 返回设置根目录：底栏恢复。
    await tester.binding.handlePopRoute();
    await settle(tester);
    expectDockVisible(tester);
    expect(find.byType(MiniPlayerCapsule), findsOneWidget);
  });

  testWidgets('subpage without playback shows neither dock nor capsule',
      (tester) async {
    await pumpShell(tester);
    await settle(tester);

    expect(find.byType(MiniPlayerCapsule), findsNothing);

    tester.widget<MeiloDock>(find.byType(MeiloDock)).onSearch();
    await settle(tester);
    expect(find.byType(MusicSearchView), findsOneWidget);
    expect(find.byType(MeiloDock), findsNothing);
    expect(find.byType(MiniPlayerCapsule), findsNothing);
  });
}
