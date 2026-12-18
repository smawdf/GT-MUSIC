import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/main.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/artist_page.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/home.dart';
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
    // Shell owns ambient/repeating animations; pump past nav-hide + dock-morph.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<AppState> pumpShell(
    WidgetTester tester, {
    bool disableAnimations = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final theme = ThemeController(initialMode: ThemeMode.light);
    final mode = ModeController();
    final state = AppState()
      ..bookId = 'test-book';
    addTearDown(theme.dispose);
    addTearDown(mode.dispose);
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        child: ModeScope(
          controller: mode,
          child: MediaQuery(
            data: MediaQueryData.fromView(tester.view).copyWith(
              disableAnimations: disableAnimations,
            ),
            child: MaterialApp(
              home: Shell(themeController: theme, testState: state),
            ),
          ),
        ),
      ),
    );
    if (!disableAnimations) {
      await settle(tester);
    } else {
      await tester.pump();
    }
    return state;
  }

  /// Capsule bottom edge relative to search field top: 58dp above dock when
  /// search is open, 0 when closed. Mid-transition values land between.
  double capsuleToSearchGap(WidgetTester tester) {
    final fieldTop = tester.getTopLeft(find.byType(IosSearchField)).dy;
    final capsuleBottom = tester.getBottomLeft(find.byType(MiniPlayerCapsule)).dy;
    return fieldTop - capsuleBottom;
  }

  const artist = MusicSearchRow(
    kind: MusicSearchKind.artist,
    source: MusicSearchSource.netease,
    id: '8',
    title: 'Artist',
  );

  Future<MusicSearchView> openArtist(WidgetTester tester) async {
    await pumpShell(tester);
    await tester.tap(find.byKey(const Key('dock-lightweight-search')));
    await settle(tester);
    final search = tester.widget<MusicSearchView>(find.byType(MusicSearchView));
    search.onOpenArtist!(artist);
    await settle(tester);
    expect(find.byType(ArtistPage), findsOneWidget);
    expect(find.byType(MusicSearchView), findsNothing);
    return search;
  }

  bool artistTicks(WidgetTester tester) => TickerMode.getValuesNotifier(
    tester.element(find.byType(ArtistPage)),
  ).value.enabled;

  testWidgets('艺术家返回搜索时暂停头图动画并复用原搜索页和迷你条', (tester) async {
    final search = await openArtist(tester);
    final mini = tester.widget<MiniPlayerCapsule>(find.byType(MiniPlayerCapsule));
    expect(artistTicks(tester), isTrue);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(artistTicks(tester), isFalse);
    expect(tester.widget(find.byType(MusicSearchView)), same(search));
    expect(tester.widget(find.byType(MiniPlayerCapsule)), same(mini));
    expect(tester.getTopLeft(find.byType(ArtistPage)).dx, inExclusiveRange(0, 390));
    await settle(tester);
    expect(find.byType(ArtistPage), findsNothing);
    expect(tester.widget(find.byType(MiniPlayerCapsule)), same(mini));
    expect(capsuleToSearchGap(tester), closeTo(8, 0.1));
    expect(find.byType(MiniPlayerCapsule).hitTestable(), findsOneWidget);
  });

  testWidgets('侧滑返回搜索时迷你条跟手，取消后头图恢复，完成后搜索仍能操作', (tester) async {
    final search = await openArtist(tester);
    double miniY() => tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy;
    final start = miniY();
    for (final distance in [72.0, 224.0]) {
      final drag = await tester.startGesture(const Offset(4, 410));
      await drag.moveBy(const Offset(22, 0));
      await tester.pump();
      await drag.moveBy(Offset(distance, 0));
      await tester.pump(const Duration(microseconds: 8333));
      final dx = tester.getTopLeft(find.byType(ArtistPage)).dx;
      expect(dx, greaterThan(0));
      expect(start - miniY(), closeTo(58 * dx / 390, 0.1));
      expect(artistTicks(tester), isFalse);
      expect(tester.widget(find.byType(MusicSearchView)), same(search));
      if (distance < 100) {
        await drag.cancel();
        await settle(tester);
        expect(miniY(), closeTo(start, 0.1));
        expect(artistTicks(tester), isTrue);
        expect(find.byType(MusicSearchView), findsNothing);
      } else {
        await drag.up();
        await settle(tester);
        expect(find.byType(ArtistPage), findsNothing);
        expect(tester.widget(find.byType(MusicSearchView)), same(search));
        expect(capsuleToSearchGap(tester), closeTo(8, 0.1));
        expect(find.byType(EditableText).hitTestable(), findsOneWidget);
      }
    }
  });

  testWidgets('首页滚动触发底栏形变，弹簧抵达两端后停止刷新', (tester) async {
    await pumpShell(tester);
    final home = tester.element(find.byType(HomeView));
    final morph = tester.widget<MeiloDock>(find.byType(MeiloDock)).morph;
    var ticks = 0;
    void tick() => ticks++;
    morph.addListener(tick);
    addTearDown(() => morph.removeListener(tick));
    for (final offset in [100.0, 0.0]) {
      ScrollUpdateNotification(
        metrics: FixedScrollMetrics(
          minScrollExtent: 0,
          maxScrollExtent: 1200,
          pixels: offset,
          viewportDimension: 844,
          axisDirection: AxisDirection.down,
          devicePixelRatio: 1,
        ),
        context: home,
      ).dispatch(home);
      await tester.pump();
      for (var i = 0; i < 36; i++) {
        await tester.pump(const Duration(microseconds: 8333));
      }
      expect(morph.value, offset > 0 ? 1.0 : 0.0);
      final settled = ticks;
      await tester.pump(const Duration(milliseconds: 80));
      expect(ticks, settled);
    }
  });

  testWidgets('搜索转场复用底栏，完全覆盖后首页保留但不再绘制', (tester) async {
    await pumpShell(tester);
    final home = tester.widget<HomeView>(find.byType(HomeView));
    await tester.tap(find.byKey(const Key('dock-lightweight-search')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 64));
    final dock = tester.widget<MeiloDock>(find.byType(MeiloDock));
    await tester.pump(const Duration(milliseconds: 32));
    expect(tester.widget<MeiloDock>(find.byType(MeiloDock)), same(dock));
    await settle(tester);
    expect(find.byType(HomeView), findsNothing);
    expect(tester.widget(find.byType(HomeView, skipOffstage: false)), same(home));
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(tester.widget(find.byType(HomeView)), same(home));
  });

  testWidgets('搜索进场途中返回时从当前位置接续，不跳帧', (tester) async {
    await pumpShell(tester);
    await tester.tap(find.byKey(const Key('dock-lightweight-search')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    double left() => tester.getTopLeft(find.byType(IosSearchField)).dx;
    final before = left();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(left(), closeTo(before, 0.1));
    await tester.pump(const Duration(milliseconds: 32));
    expect(left(), greaterThan(before));
    await settle(tester);
    expect(find.byType(MeiloDock), findsOneWidget);
  });

  testWidgets('搜索首帧立即返回会取消底栏退场', (tester) async {
    await pumpShell(tester);
    await tester.tap(find.byKey(const Key('dock-lightweight-search')));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(MusicSearchView), findsNothing);
    expect(find.byKey(const Key('dock-lightweight-search')).hitTestable(),
        findsOneWidget);
  });

  testWidgets('open: mid-transition both layers animate, settle at 8dp gap',
      (tester) async {
    await pumpShell(tester);

    // 顶层展开态：MeiloDock(60) + gap(8) + MiniPlayer(50) + margin(16) => top = 710.
    // 搜索稳态：IosFloatingSearchDock(50) + gap(8) + MiniPlayer(50) + margin(16) => top = 720.
    // 因为 _navHide 与 _layerEnter 完全同频同曲线，胶囊在 710 -> 720 做 10dp 单调滑行，
    // 绝不会先掉下去再反弹。
    final closedCapsuleY = tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy;

    await tester.tap(find.byKey(const Key('dock-lightweight-search')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));

    expect(find.byType(MusicSearchView), findsOneWidget,
        reason: 'search page must mount during entrance');
    expect(find.byType(MiniPlayerCapsule), findsOneWidget,
        reason: 'capsule stays mounted during entrance');
    final midY = tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy;
    expect(midY, greaterThan(closedCapsuleY),
        reason: 'capsule must glide monotonically from 60dp dock slot toward 50dp search slot');
    expect(midY, lessThan(closedCapsuleY + 10.0),
        reason: 'capsule must stay within the 10dp glide range with zero dip/overshoot');
    // 与全站二级页统一的 Cupertino 右→左全宽推入：过渡中途整页（含底部搜索框）
    // 保持原尺寸从右侧平移入场，不做额外缩放变形。
    final midFieldRect = tester.getRect(find.byType(IosSearchField));

    await settle(tester);

    final settledFieldRect = tester.getRect(find.byType(IosSearchField));
    expect(midFieldRect.left, greaterThan(settledFieldRect.left),
        reason: 'search page must slide in horizontally from the right like all subpages');
    expect(midFieldRect.width, closeTo(settledFieldRect.width, 0.5),
        reason: 'search pill keeps full width without distortion during Cupertino push');
    expect(find.byType(IosBackButton), findsOneWidget,
        reason: 'search top bar provides the standard app-wide IosBackButton');
    expect(find.byType(IosFloatingSearchDock), findsOneWidget);
    expect(tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy,
        closeTo(closedCapsuleY + 10.0, 0.5),
        reason: 'capsule settles exactly 10dp lower (60dp dock -> 50dp search bar)');
    expect(capsuleToSearchGap(tester), closeTo(8.0, 1.0),
        reason: 'capsule and search field align with the exact 8dp gap');
  });

  testWidgets('close: top-left IosBackButton slides page out to right and restores dock',
      (tester) async {
    await pumpShell(tester);
    final closedCapsuleY = tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy;

    await tester.tap(find.byKey(const Key('dock-lightweight-search')));
    await settle(tester);

    final openCapsuleY = tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy;
    final openFieldLeft = tester.getRect(find.byType(IosSearchField)).left;
    expect(openCapsuleY, closeTo(closedCapsuleY + 10.0, 0.5));

    await tester.tap(find.byType(IosBackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));

    expect(find.byType(MusicSearchView), findsOneWidget,
        reason: 'search page must remain mounted mid-exit');
    expect(tester.getRect(find.byType(IosSearchField)).left,
        greaterThan(openFieldLeft),
        reason: 'closing search must slide out to the right like all subpages');
    expect(find.byType(MiniPlayerCapsule), findsOneWidget);
    final midY = tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy;
    expect(midY, lessThan(openCapsuleY),
        reason: 'capsule must glide smoothly back toward dock slot mid-exit');
    expect(midY, greaterThan(closedCapsuleY),
        reason: 'capsule must not snap or overshoot past dock slot mid-exit');

    await settle(tester);

    expect(find.byType(MusicSearchView), findsNothing,
        reason: 'search page must unmount after exit');
    expect(find.byType(MeiloDock), findsOneWidget,
        reason: 'MeiloDock must be restored');
    expect(find.byType(MiniPlayerCapsule), findsOneWidget);
    expect(tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy,
        closeTo(closedCapsuleY, 1.0),
        reason: 'capsule returns to its exact closed position');
  });

  testWidgets('reduced motion: open and close land immediately, no residual offset',
      (tester) async {
    await pumpShell(tester, disableAnimations: true);

    final closedY = tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy;

    await tester.tap(find.byKey(const Key('dock-lightweight-search')));
    await tester.pump();
    await tester.pump();

    expect(find.byType(MusicSearchView), findsOneWidget);
    expect(find.byType(MeiloDock), findsNothing,
        reason: 'reduced motion hides MeiloDock immediately without lag');
    expect(tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy,
        closeTo(closedY + 10.0, 1.0),
        reason: 'reduced motion lands immediately at the 50dp search-bar slot');
    expect(capsuleToSearchGap(tester), closeTo(8.0, 1.0));

    await tester.tap(find.byKey(const ValueKey('search-close-btn')));
    await tester.pump();
    await tester.pump();

    expect(find.byType(MusicSearchView), findsNothing);
    expect(find.byType(MeiloDock), findsOneWidget);
    expect(tester.getTopLeft(find.byType(MiniPlayerCapsule)).dy,
        closeTo(closedY, 1.0),
        reason: 'reduced motion lands immediately at the closed dock slot');
  });

  testWidgets('internal filter: browse → active reveals filter with stable keys',
      (tester) async {
    await pumpShell(tester);
    await tester.tap(find.byKey(const Key('dock-lightweight-search')));
    await settle(tester);

    // Browse state: filter section is hidden, existing keys absent.
    expect(find.byKey(const ValueKey('search-filter-visible')), findsNothing);
    expect(find.byKey(const ValueKey('search-filter-hidden')), findsOneWidget);

    // Focus + type a keyword to enter the active/result state.
    await tester.tap(find.byType(CupertinoTextField));
    await tester.enterText(find.byType(CupertinoTextField), '晴天');
    await tester.pump();

    expect(find.byKey(const ValueKey('search-filter-visible')), findsOneWidget,
        reason: 'filter section must reveal after entering active state');
    // All original ValueKeys remain intact through the animated transition.
    expect(find.byKey(const ValueKey('music-search-scope')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-scope-online')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-scope-library')), findsOneWidget);
    expect(
      find.byKey(ValueKey('search-kind-${MusicSearchKind.song.name}')),
      findsOneWidget,
      reason: 'type pill keys must remain unchanged',
    );

    await settle(tester);
    expect(find.byKey(const ValueKey('search-filter-visible')), findsOneWidget);
    expect(tester.widget<CupertinoTextField>(find.byType(CupertinoTextField))
        .controller!.text, '晴天');
  });

  testWidgets('type pills: text is vertically and horizontally centered',
      (tester) async {
    await pumpShell(tester);
    await tester.tap(find.byKey(const Key('dock-lightweight-search')));
    await settle(tester);

    await tester.tap(find.byType(CupertinoTextField));
    await settle(tester);

    for (final kind in ['song', 'playlist']) {
      final pillKey = ValueKey('search-kind-$kind');
      final pillRect = tester.getRect(find.byKey(pillKey));
      final textRect = tester.getRect(
        find.descendant(of: find.byKey(pillKey), matching: find.byType(Text)),
      );
      expect(textRect.center.dy, closeTo(pillRect.center.dy, 1.0),
          reason: '$kind pill text must be vertically centered');
      expect(textRect.center.dx, closeTo(pillRect.center.dx, 1.0),
          reason: '$kind pill text must be horizontally centered');
    }
  });

  testWidgets('browse → input → browse crossfades without layout jump',
      (tester) async {
    await pumpShell(tester);
    await tester.tap(find.byKey(const Key('dock-lightweight-search')));
    await settle(tester);
    expect(find.byKey(const ValueKey('search-body-browse')), findsOneWidget);

    await tester.tap(find.byType(CupertinoTextField));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    expect(find.byKey(const ValueKey('search-body-idle')), findsOneWidget,
        reason: 'idle body must mount during browse→input crossfade');
    final midHeight = tester
        .getRect(find.ancestor(
          of: find.byKey(const ValueKey('search-body-idle')),
          matching: find.byType(AnimatedSwitcher),
        ))
        .height;
    expect(midHeight, greaterThan(0),
        reason: 'crossfade stack must keep finite height mid-transition');

    await settle(tester);
    expect(find.byKey(const ValueKey('search-body-browse')), findsNothing,
        reason: 'browse body must be gone after input settles');
    expect(find.byKey(const ValueKey('search-body-idle')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('search-cancel-btn')));
    await settle(tester);
    expect(find.byKey(const ValueKey('search-body-browse')), findsOneWidget,
        reason: 'cancel must restore browse body');
  });

  testWidgets('keyboard hide tracks viewInsets immediately, no dip or lag',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Widget buildDock(EdgeInsets viewInsets) {
      final media = MediaQueryData.fromView(tester.view).copyWith(
        padding: const EdgeInsets.only(bottom: 24),
        viewInsets: viewInsets,
      );
      return MediaQuery(
        data: media,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox.expand(
            child: Stack(
              children: <Widget>[
                const Positioned.fill(child: ColoredBox(color: Colors.white)),
                Positioned.fill(
                  child: LiquidGlassWidgets.wrap(
                    child: IosFloatingSearchDock(
                      controller: TextEditingController(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(
        buildDock(const EdgeInsets.only(bottom: 300)));
    await tester.pump();

    expect(find.byType(AnimatedPadding), findsNothing,
        reason: 'dock must not animate keyboard-driven padding');
    expect(844.0 - tester.getBottomLeft(find.byType(IosSearchField)).dy,
        closeTo(310.0, 1.0),
        reason: 'keyboard open: dock field sits at 300 + 10 = 310dp from bottom');

    await tester.pumpWidget(buildDock(const EdgeInsets.only(bottom: 10)));
    await tester.pump();

    final afterShrink = 844.0 -
        tester.getBottomLeft(find.byType(IosSearchField)).dy;
    expect(afterShrink, closeTo(40.0, 1.0),
        reason: 'small viewInsets must clamp immediately to resting 40dp');
    expect(afterShrink, greaterThanOrEqualTo(40.0),
        reason: 'dock must never dip below resting 40dp');

    await tester.pumpWidget(buildDock(EdgeInsets.zero));
    await tester.pump();

    expect(844.0 - tester.getBottomLeft(find.byType(IosSearchField)).dy,
        closeTo(40.0, 1.0),
        reason: 'hidden keyboard must land at resting 40dp in one frame');
  });
}
