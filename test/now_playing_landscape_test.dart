import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/core/player_orientation.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/more_actions.dart';
import 'package:gt_listen/ui/music_queue_page.dart';
import 'package:gt_listen/ui/lyrics_view.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:shared_preferences/shared_preferences.dart';

BookAudio _song(String id, String title, String artist, String rid) => BookAudio(
      id: id,
      albumId: 1,
      title: title,
      artist: artist,
      total: 1,
      cover: '',
      palette: null,
      episodes: [Episode(index: 1, rid: rid, name: title, duration: 215)],
    );

bool _contains(Rect outer, Rect inner) =>
    outer.left <= inner.left &&
    outer.top <= inner.top &&
    outer.right >= inner.right &&
    outer.bottom >= inner.bottom;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PlayerOrientation', () {
    late List<List<DeviceOrientation>> orientationCalls;
    late List<SystemUiMode> uiModeCalls;

    setUp(() {
      orientationCalls = <List<DeviceOrientation>>[];
      uiModeCalls = <SystemUiMode>[];
      PlayerOrientation.instance.resetForTest();
      PlayerOrientation.instance.setPreferredOrientationsOverride =
          (orientations) async {
        orientationCalls.add(orientations);
      };
      PlayerOrientation.instance.setEnabledSystemUIModeOverride =
          (mode) async {
        uiModeCalls.add(mode);
      };
    });

    tearDown(() => PlayerOrientation.instance.resetForTest());

    test('初始为竖屏锁定且非沉浸', () {
      expect(PlayerOrientation.instance.mode, PlayerOrientationMode.portraitLocked);
      expect(PlayerOrientation.instance.immersive, isFalse);
      expect(orientationCalls, isEmpty);
      expect(uiModeCalls, isEmpty);
    });

    test('enableNowPlayingAutoRotate 允许竖/左横/右横且幂等', () async {
      final po = PlayerOrientation.instance;
      await po.enableNowPlayingAutoRotate();
      expect(po.mode, PlayerOrientationMode.autoRotate);
      expect(orientationCalls, [
        <DeviceOrientation>[
          DeviceOrientation.portraitUp,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      ]);
      await po.enableNowPlayingAutoRotate();
      expect(orientationCalls.length, 1);
    });

    test('forceLandscape 只锁左右横且幂等', () async {
      final po = PlayerOrientation.instance;
      await po.forceLandscape();
      expect(po.mode, PlayerOrientationMode.landscapeForced);
      expect(orientationCalls, [
        <DeviceOrientation>[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      ]);
      await po.forceLandscape();
      expect(orientationCalls.length, 1);
    });

    test('toggleLandscape(false) 强制横屏', () async {
      await PlayerOrientation.instance.toggleLandscape(currentlyLandscape: false);
      expect(PlayerOrientation.instance.mode, PlayerOrientationMode.landscapeForced);
      expect(orientationCalls.length, 1);
    });

    test('toggleLandscape(true) 回竖屏锁并退出沉浸', () async {
      final po = PlayerOrientation.instance;
      await po.setImmersive(true);
      await po.forceLandscape();
      await po.toggleLandscape(currentlyLandscape: true);
      expect(po.mode, PlayerOrientationMode.portraitLocked);
      expect(po.immersive, isFalse);
      expect(orientationCalls.last, <DeviceOrientation>[DeviceOrientation.portraitUp]);
      expect(uiModeCalls.last, SystemUiMode.edgeToEdge);
    });

    test('setImmersive 切换 sticky / edgeToEdge 且幂等', () async {
      final po = PlayerOrientation.instance;
      await po.setImmersive(true);
      expect(po.immersive, isTrue);
      expect(uiModeCalls, <SystemUiMode>[SystemUiMode.immersiveSticky]);
      await po.setImmersive(true);
      expect(uiModeCalls.length, 1);
      await po.setImmersive(false);
      expect(po.immersive, isFalse);
      expect(uiModeCalls.last, SystemUiMode.edgeToEdge);
      await po.setImmersive(false);
      expect(uiModeCalls.length, 2);
    });

    test('lockPortrait 同时恢复竖屏与 edgeToEdge', () async {
      final po = PlayerOrientation.instance;
      await po.forceLandscape();
      await po.setImmersive(true);
      await po.lockPortrait();
      expect(po.mode, PlayerOrientationMode.portraitLocked);
      expect(po.immersive, isFalse);
      expect(orientationCalls.last, <DeviceOrientation>[DeviceOrientation.portraitUp]);
      expect(uiModeCalls.last, SystemUiMode.edgeToEdge);
    });
  });

  group('AmLayout.isLandscapePlay & LandscapePlayPlan', () {
    const landscapeSizes = <Size>[
      Size(640, 360),
      Size(800, 360),
      Size(844, 390),
      Size(915, 412),
      Size(1024, 768),
      Size(1280, 800),
    ];

    test('isLandscapePlay 区分竖屏/窄屏与横屏/宽平板', () {
      for (final size in const <Size>[
        Size(360, 640),
        Size(390, 844),
        Size(412, 915),
        Size(400, 360),
        Size(800, 600),
      ]) {
        expect(AmLayout.isLandscapePlay(size), isFalse, reason: '$size');
      }
      for (final size in landscapeSizes) {
        expect(AmLayout.isLandscapePlay(size), isTrue, reason: '$size');
      }
    });

    test('landscapePlayPlan 两态几何互不重叠、全在界内且留缝', () {
      for (final size in landscapeSizes) {
        final plan = AmLayout.landscapePlayPlan(size);
        final bounds = Rect.fromLTWH(0, 0, size.width, size.height);
        expect(plan.hMargin, greaterThanOrEqualTo(12));
        expect(plan.vMargin, greaterThanOrEqualTo(8));
        expect(plan.gutter, greaterThanOrEqualTo(12));
        expect(_contains(bounds, plan.splitArtRect), isTrue, reason: '$size');
        expect(_contains(bounds, plan.splitControlsRect), isTrue, reason: '$size');
        expect(_contains(bounds, plan.rightPaneRect), isTrue, reason: '$size');
        expect(_contains(bounds, plan.focusArtRect), isTrue, reason: '$size');
        expect(_contains(bounds, plan.focusControlsRect), isTrue, reason: '$size');
        expect(plan.splitArtRect.overlaps(plan.splitControlsRect), isFalse, reason: '$size');
        expect(plan.splitArtRect.overlaps(plan.rightPaneRect), isFalse, reason: '$size');
        expect(plan.splitControlsRect.overlaps(plan.rightPaneRect), isFalse, reason: '$size');
        expect(plan.focusArtRect.overlaps(plan.focusControlsRect), isFalse, reason: '$size');
        expect(plan.focusArtRect.overlaps(plan.rightPaneRect), isFalse, reason: '$size');
        expect(
          plan.focusControlsRect.left,
          greaterThanOrEqualTo(plan.rightPaneRect.left),
          reason: '$size focus controls occupy right pane',
        );
        expect(
          plan.rightPaneRect.left - plan.splitArtRect.right,
          greaterThanOrEqualTo(plan.gutter),
          reason: '$size gutter',
        );
        expect(plan.splitShowVolume, size.height - plan.vMargin * 2 >= 410, reason: '$size');
        expect(plan.splitControlsBaseHeight,
            plan.splitShowVolume ? AmLayout.splitControlsHeightWithVolume : AmLayout.splitControlsHeightCompact);
        expect(plan.focusControlsBaseHeight, AmLayout.focusControlsBaseHeight);
        expect(
          plan.splitControlsRect.top - plan.splitArtRect.bottom,
          inInclusiveRange(8.0, 18.0),
          reason: '$size art gap',
        );
        expect(
          plan.rightPaneRect.left - (plan.splitArtRect.right + plan.gutter),
          greaterThanOrEqualTo(0),
          reason: '$size gutter',
        );
      }
    });

    test('landscapePlayPlan 插值端点与中点', () {
      for (final size in landscapeSizes) {
        final plan = AmLayout.landscapePlayPlan(size);
        expect(plan.artRectAt(0), plan.focusArtRect);
        expect(plan.controlsRectAt(0), plan.focusControlsRect);
        expect(plan.artRectAt(1), plan.splitArtRect);
        expect(plan.controlsRectAt(1), plan.splitControlsRect);
        final midArt = plan.artRectAt(0.5);
        final midControls = plan.controlsRectAt(0.5);
        expect(midArt.center.dx, closeTo((plan.focusArtRect.center.dx + plan.splitArtRect.center.dx) / 2, 0.001));
        expect(midControls.center.dy,
            closeTo((plan.focusControlsRect.center.dy + plan.splitControlsRect.center.dy) / 2, 0.001));
        for (final p in const <double>[0.0, 1.0]) {
          expect(
            plan.artRectAt(p).overlaps(plan.controlsRectAt(p)),
            isFalse,
            reason: '$size p=$p',
          );
        }
        // 过渡途中封面与控制区可能短暂相交，但整体仍须留在舞台界内。
        final bounds = Rect.fromLTWH(0, 0, size.width, size.height);
        expect(_contains(bounds, plan.artRectAt(0.5)), isTrue, reason: '$size');
        expect(_contains(bounds, plan.controlsRectAt(0.5)), isTrue, reason: '$size');
      }
    });
  });

  group('NowPlaying 横屏', () {
    late AppState state;
    late PlayerService player;
    late bool closed;
    late int toggleCount;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      PlayerOrientation.instance.resetForTest();
      PlayerOrientation.instance.setPreferredOrientationsOverride = (_) async {};
      PlayerOrientation.instance.setEnabledSystemUIModeOverride = (_) async {};
      state = AppState();
      state.db['m1'] = _song('m1', '晴天', '周杰伦', 'kw:1');
      state.db['m2'] = _song('m2', '稻香', '周杰伦', 'kw:2');
      state.setBook('m1');
      player = PlayerService(state);
      closed = false;
      toggleCount = 0;
    });

    tearDown(() {
      PlayerOrientation.instance.resetForTest();
    });

    Future<void> pumpAt(
      WidgetTester tester,
      Size size, {
      bool fullBleedCover = false,
      bool useDefaultToggle = false,
      VoidCallback? onToggleLandscape,
      GestureDragStartCallback? onSheetDragStart,
      GestureDragUpdateCallback? onSheetDragUpdate,
      GestureDragEndCallback? onSheetDragEnd,
    }) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: size),
          child: MaterialApp(
            theme: ThemeData(brightness: Brightness.dark),
            home: Scaffold(
              body: NowPlaying(
                state: state,
                player: player,
                palette: CoverPalette.fallback,
                dark: true,
                fullBleedCover: fullBleedCover,
                onClose: () => closed = true,
                onToggleLandscape: useDefaultToggle
                    ? null
                    : (onToggleLandscape ?? () => toggleCount++),
                onSheetDragStart: onSheetDragStart,
                onSheetDragUpdate: onSheetDragUpdate,
                onSheetDragEnd: onSheetDragEnd,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('多种横屏尺寸零溢出且渲染横屏舞台与顶部动作', (tester) async {
      for (final size in const <Size>[
        Size(640, 360),
        Size(844, 390),
        Size(915, 412),
        Size(1280, 800),
      ]) {
        await pumpAt(tester, size);
        expect(find.byKey(const ValueKey<String>('am-landscape-stage')), findsOneWidget, reason: '$size');
        expect(find.byKey(const Key('am-landscape-top-actions')), findsOneWidget, reason: '$size');
        expect(find.byKey(const Key('am-landscape-toggle')), findsOneWidget, reason: '$size');
        expect(find.byKey(const Key('am-landscape-close')), findsOneWidget, reason: '$size');
        expect(tester.takeException(), isNull, reason: '$size');
      }
    });

    testWidgets('进入横屏自动打开歌词分栏并启用沉浸', (tester) async {
      await pumpAt(tester, const Size(844, 390), useDefaultToggle: true);
      expect(find.byType(LyricsPane), findsOneWidget);
      expect(PlayerOrientation.instance.immersive, isTrue);
      final art = tester.getRect(find.byType(CoverArt).first);
      final lyrics = tester.getRect(find.byType(LyricsPane).first);
      expect(art.right, lessThan(lyrics.left));
      expect(tester.takeException(), isNull);
    });

    testWidgets('点歌词按钮平滑切到封面聚焦态，左右布局且零溢出', (tester) async {
      await pumpAt(tester, const Size(844, 390));
      expect(find.byType(LyricsPane), findsOneWidget);
      await tester.tap(find.byIcon(AppIcons.lyricsFilled).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      final art = tester.getRect(find.byType(CoverArt).first);
      final controls = tester.getRect(find.byIcon(AppIcons.queue).first);
      expect(art.center.dx, lessThan(controls.center.dx));
      expect(tester.takeException(), isNull);
    });

    testWidgets('点队列按钮右栏切到 MusicQueuePage 且封面留在左侧', (tester) async {
      await pumpAt(tester, const Size(844, 390));
      await tester.tap(find.byIcon(AppIcons.queue).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(MusicQueuePage), findsWidgets);
      final art = tester.getRect(find.byType(CoverArt).first);
      final queue = tester.getRect(find.byType(MusicQueuePage).first);
      expect(art.right, lessThanOrEqualTo(queue.left));
      expect(tester.takeException(), isNull);
    });

    testWidgets('横屏右上角切换和收起按钮触发对应回调', (tester) async {
      await pumpAt(tester, const Size(844, 390));
      await tester.tap(find.byKey(const Key('am-landscape-toggle')));
      expect(toggleCount, 1);
      await tester.tap(find.byKey(const Key('am-landscape-close')));
      expect(closed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('竖屏横屏按钮与更多菜单横屏播放入口', (tester) async {
      await pumpAt(tester, const Size(390, 844));
      expect(find.byKey(const Key('am-landscape-toggle')), findsOneWidget);
      await tester.tap(find.byKey(const Key('am-landscape-toggle')));
      expect(toggleCount, 1);
      await tester.tap(find.byIcon(AppIcons.more).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      expect(find.byKey(const ValueKey<String>('more-landscape')), findsOneWidget);
      expect(find.text('横屏播放'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('横屏全出血封面使用 am-landscape-ambient-cover 且零溢出', (tester) async {
      await pumpAt(tester, const Size(844, 390), fullBleedCover: true);
      final mask = find.byKey(const ValueKey<String>('am-landscape-ambient-cover'));
      expect(mask, findsOneWidget);
      expect(tester.widget<ShaderMask>(mask).blendMode, BlendMode.dstIn);
      expect(find.byKey(const ValueKey<String>('am-full-bleed-artwork')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('卸载横屏 NowPlaying 后退出沉浸', (tester) async {
      await pumpAt(tester, const Size(844, 390), useDefaultToggle: true);
      expect(PlayerOrientation.instance.immersive, isTrue);
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();
      expect(PlayerOrientation.instance.immersive, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('横屏队列吸顶控制条位于右上角悬浮胶囊下方，无点击重叠', (tester) async {
      state.queue.setList([
        const QueueItem('m1', 1),
        const QueueItem('m2', 1),
      ], startAt: 0);
      await pumpAt(tester, const Size(844, 390));
      await tester.tap(find.byIcon(AppIcons.queue).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final topActions = tester.getRect(find.byKey(const Key('am-landscape-top-actions')));
      final queueRect = tester.getRect(find.byType(MusicQueuePage).first);
      final autoplayBtn = tester.getRect(find.byKey(const ValueKey<String>('queue-autoplay-btn')).first);
      expect(queueRect.top, greaterThanOrEqualTo(topActions.bottom));
      expect(autoplayBtn.top, greaterThanOrEqualTo(topActions.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('横屏歌词分栏态下左侧封面区仍支持纵向拖拽收起', (tester) async {
      var dragDeltaY = 0.0;
      var dragEnded = false;
      await pumpAt(
        tester,
        const Size(844, 390),
        onSheetDragStart: (_) {},
        onSheetDragUpdate: (d) => dragDeltaY += d.delta.dy,
        onSheetDragEnd: (_) => dragEnded = true,
      );
      expect(find.byType(LyricsPane), findsOneWidget);
      final artCenter = tester.getCenter(find.byType(CoverArt).first);
      await tester.dragFrom(artCenter, const Offset(0, 90));
      await tester.pump();
      expect(dragDeltaY, greaterThan(20));
      expect(dragEnded, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('不传 onToggleLandscape 时回退调用 PlayerOrientation.toggleLandscape', (tester) async {
      await pumpAt(tester, const Size(390, 844), useDefaultToggle: true);
      await tester.tap(find.byKey(const Key('am-landscape-toggle')));
      await tester.pump();
      expect(PlayerOrientation.instance.mode, PlayerOrientationMode.landscapeForced);

      await pumpAt(tester, const Size(844, 390), useDefaultToggle: true);
      await tester.tap(find.byKey(const Key('am-landscape-toggle')));
      await tester.pump();
      expect(PlayerOrientation.instance.mode, PlayerOrientationMode.portraitLocked);
      expect(PlayerOrientation.instance.immersive, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('360dp 窄屏下超过 4 格的更多快捷条横向滚动且不挤压宽度', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(360, 640)),
          child: MaterialApp(
            theme: ThemeData(brightness: Brightness.dark),
            home: Scaffold(
              body: MoreActionsSheet(
                dark: true,
                sortOrder: MoreSortOrder.values.first,
                customOrder: const <String>[],
                liked: false,
                trackTitle: '晴天',
                trackArtist: '周杰伦',
                onDownload: () {},
                onShareLyrics: () {},
                onShareSong: () {},
                onOpenArtist: () {},
                onToggleLandscape: () {},
                onPick: (_) {},
                onSort: (_) {},
                onCustomOrder: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final strip = find.byKey(const ValueKey<String>('more-quick-tile-strip'));
      expect(strip, findsOneWidget);
      expect(
        find.ancestor(of: strip, matching: find.byType(SingleChildScrollView)),
        findsWidgets,
      );
      final tileRect = tester.getRect(find.byKey(const ValueKey<String>('more-landscape')));
      expect(tileRect.width, greaterThanOrEqualTo(74.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('竖屏歌词态控制区显隐驱动横屏按钮透明度', (tester) async {
      state.playing = true;
      await pumpAt(tester, const Size(390, 844));
      await tester.tap(find.byIcon(AppIcons.lyrics).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final stateEl = tester.state<NowPlayingState>(find.byType(NowPlaying));
      expect(stateEl.debugPane, NowPlayingPane.lyrics);
      expect(stateEl.debugControlsFade, closeTo(0.0, 0.001));
      double buttonOpacity() {
        final op = find.ancestor(
          of: find.byKey(const Key('am-landscape-toggle')),
          matching: find.byType(Opacity),
        );
        return tester.widgetList<Opacity>(op).last.opacity;
      }
      expect(buttonOpacity(), closeTo(1.0, 0.001));
      // 播放中 5 秒后控制区自动隐藏，横屏按钮同步淡出。
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 400));
      expect(stateEl.debugControlsFade, closeTo(1.0, 0.001));
      expect(buttonOpacity(), closeTo(0.0, 0.001));
      expect(tester.takeException(), isNull);
    });

    testWidgets('横屏控制栏永不自动隐藏，退回竖屏按用户是否切过 pane 恢复', (tester) async {
      state.playing = true;
      await pumpAt(tester, const Size(844, 390));
      var np = tester.state<NowPlayingState>(find.byType(NowPlaying));
      expect(np.debugIsLandscape, isTrue);
      expect(np.debugControlsFade, closeTo(0.0, 0.001));
      await tester.pump(const Duration(seconds: 6));
      expect(np.debugControlsFade, closeTo(0.0, 0.001));
      expect(np.debugPane, NowPlayingPane.lyrics);
      // 未手动切 pane：退回竖屏自动恢复 main 态。
      await pumpAt(tester, const Size(390, 844));
      np = tester.state<NowPlayingState>(find.byType(NowPlaying));
      expect(np.debugIsLandscape, isFalse);
      expect(np.debugPane, NowPlayingPane.main);
      expect(np.debugControlsFade, closeTo(0.0, 0.001));

      // 横屏中用户主动切到队列再切回歌词：退回竖屏保持歌词态且控制栏可见。
      await pumpAt(tester, const Size(844, 390));
      await tester.tap(find.byIcon(AppIcons.queue).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byIcon(AppIcons.lyrics).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      np = tester.state<NowPlayingState>(find.byType(NowPlaying));
      expect(np.debugPane, NowPlayingPane.lyrics);
      expect(np.debugControlsFade, closeTo(0.0, 0.001));
      await pumpAt(tester, const Size(390, 844));
      np = tester.state<NowPlayingState>(find.byType(NowPlaying));
      expect(np.debugPane, NowPlayingPane.lyrics);
      expect(np.debugControlsFade, closeTo(0.0, 0.001));
      expect(tester.takeException(), isNull);
    });
  });
}
