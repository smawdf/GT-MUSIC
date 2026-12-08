import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/main.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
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
    final topTabCapsuleY = tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy;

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
    // 导航栏消失后，迷你播放条必须下移（吃掉原本导航栏 60dp + 间距 8dp = 68dp 的位置），
    // 而不是悬在半空原地不动。
    final subpageCapsuleY = tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy;
    expect(subpageCapsuleY, closeTo(topTabCapsuleY + 68.0, 1.0),
        reason: 'mini player must move down to bottom where nav bar was');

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
