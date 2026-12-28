import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/liquid_theme_reveal.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/appearance.dart';
import 'package:gt_listen/ui/interlude_dots.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/ios/dot_matrix_theme_switch.dart';
import 'package:gt_listen/ui/ios/edge_swipe_back.dart';
import 'package:gt_listen/ui/ios/nav.dart';
import 'package:gt_listen/ui/ios/search_field.dart';
import 'package:gt_listen/ui/ios/swipe_track_row.dart';
import 'package:gt_listen/ui/meilo_dock.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:gt_listen/ui/player_sheet.dart';
import 'package:gt_listen/ui/pressable.dart';
import 'package:gt_listen/ui/tap_pop.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MountCounter extends StatefulWidget {
  const _MountCounter({
    required this.onInit,
    required this.onDispose,
  });

  final VoidCallback onInit;
  final VoidCallback onDispose;

  @override
  State<_MountCounter> createState() => _MountCounterState();
}

class _MountCounterState extends State<_MountCounter> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(width: 120, height: 60);
}

BookAudio _song(String id, String title, {String rid = 'kw:1'}) => BookAudio(
  id: id,
  albumId: 1,
  title: title,
  artist: '周杰伦',
  total: 1,
  cover: '',
  palette: null,
  episodes: <Episode>[Episode(index: 1, name: title, rid: rid, duration: 240)],
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('DotMatrixThemeSwitch 拖动与取消修复', () {
    testWidgets('拖动切换一次后，后续点击依然正常切换', (tester) async {
      bool isDark = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) => DotMatrixThemeSwitch(
                  isDark: isDark,
                  onChanged: (v) => setState(() => isDark = v),
                ),
              ),
            ),
          ),
        ),
      );

      // 横向拖动切到浅色
      await tester.drag(find.byType(DotMatrixThemeSwitch), const Offset(50, 0));
      await tester.pumpAndSettle();
      expect(isDark, isFalse);

      // 拖动后再单击，必须能切回深色（修复前 _didDrag 残留导致点击永久失效）
      await tester.tap(find.byType(DotMatrixThemeSwitch));
      await tester.pumpAndSettle();
      expect(isDark, isTrue);
    });

    testWidgets('横向拖动被系统取消后，不卡死且仍响应后续点击', (tester) async {
      bool isDark = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) => DotMatrixThemeSwitch(
                  isDark: isDark,
                  onChanged: (v) => setState(() => isDark = v),
                ),
              ),
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byType(DotMatrixThemeSwitch));
      final gesture = await tester.startGesture(center);
      await gesture.moveBy(const Offset(18, 0));
      await tester.pump();
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(isDark, isTrue);

      await tester.tap(find.byType(DotMatrixThemeSwitch));
      await tester.pumpAndSettle();
      expect(isDark, isFalse);
    });
  });

  group('IosScrollEdgeBackdrop & IosTopBar 修复', () {
    testWidgets('滚动毛玻璃不包在 ShaderMask 内，且折叠标题两侧留出对称避让边距', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: IosTopBar(
                progress: 1.0,
                title: '非常非常长的一段需要省略号截断的顶部页面标题文字',
                leading: IosBackButton(onPressed: () {}),
                actions: <Widget>[
                  IosGlassPillButton(
                    width: 38,
                    height: 38,
                    semanticLabel: '更多',
                    child: const Icon(Icons.more_horiz),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(find.byType(ShaderMask), findsNothing);

      final leadingRect = tester.getRect(find.byType(IosBackButton));
      final actionRect = tester.getRect(find.byType(IosGlassPillButton).last);
      final titleRect = tester.getRect(find.byType(Text).first);
      expect(titleRect.left, greaterThanOrEqualTo(leadingRect.right));
      expect(titleRect.right, lessThanOrEqualTo(actionRect.left));
    });
  });

  group('IosSlider & IosSwitch 修复', () {
    testWidgets('IosSlider 按压拖动期拇指位置 0ms 紧跟，禁用时重置按压气泡', (tester) async {
      double value = 0.2;
      bool enabled = true;
      late StateSetter outerSetState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    outerSetState = setState;
                    return IosSlider(
                      value: value,
                      enabled: enabled,
                      onChanged: (v) => setState(() => value = v),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byType(IosSlider));
      final gesture = await tester.startGesture(center);
      await gesture.moveBy(const Offset(30, 0));
      await tester.pump();

      final pos = tester.widget<AnimatedPositioned>(
        find.descendant(
          of: find.byType(IosSlider),
          matching: find.byType(AnimatedPositioned),
        ),
      );
      expect(pos.duration, Duration.zero);

      // 按压中途禁用，应清除按压态与气泡
      outerSetState(() => enabled = false);
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(IosSlider),
          matching: find.byType(Text),
        ),
        findsNothing,
      );
      await gesture.up();
    });

    testWidgets('IosSwitch 在 disableAnimations 下时长归零', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: IosSwitch(value: true, onChanged: (_) {}),
            ),
          ),
        ),
      );
      final pos = tester.widget<AnimatedPositioned>(
        find.descendant(
          of: find.byType(IosSwitch),
          matching: find.byType(AnimatedPositioned),
        ),
      );
      expect(pos.duration, Duration.zero);
    });
  });

  group('LiquidThemeReveal & AppearancePage 修复', () {
    testWidgets('延迟抓帧窗口内切回原明暗会取消过期计时器', (tester) async {
      final controller = LiquidThemeRevealController();
      addTearDown(controller.dispose);
      final commits = <ThemeMode>[];

      await tester.pumpWidget(
        MaterialApp(
          home: LiquidThemeRevealScope(
            controller: controller,
            child: LiquidThemeReveal(
              controller: controller,
              child: Builder(
                builder: (context) => Scaffold(
                  body: Column(
                    children: [
                      TextButton(
                        onPressed: () => controller.requestThemeMode(
                          context: context,
                          currentMode: ThemeMode.light,
                          targetMode: ThemeMode.dark,
                          delayBeforeCapture: const Duration(milliseconds: 120),
                          onCommit: commits.add,
                        ),
                        child: const Text('toDark'),
                      ),
                      TextButton(
                        onPressed: () => controller.requestThemeMode(
                          context: context,
                          currentMode: ThemeMode.light,
                          targetMode: ThemeMode.light,
                          onCommit: commits.add,
                        ),
                        child: const Text('stayLight'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('toDark'));
      await tester.pump(const Duration(milliseconds: 40));
      // 在 120ms 延迟抓帧前切回浅色：旧计时器必须作废
      await tester.tap(find.text('stayLight'));
      await tester.pump(const Duration(milliseconds: 200));

      expect(commits, <ThemeMode>[ThemeMode.light]);
      expect(controller.isAnimating, isFalse);
    });

    testWidgets('AppearancePage 在 disableAnimations 下背景 AnimatedContainer 时长为 0', (
      tester,
    ) async {
      final skin = SkinController();
      final state = AppState();
      addTearDown(skin.dispose);
      addTearDown(state.dispose);

      await tester.pumpWidget(
        SkinScope(
          controller: skin,
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: AppearancePage(state: state),
            ),
          ),
        ),
      );
      await tester.pump();
      final bg = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer).first,
      );
      expect(bg.duration, Duration.zero);
    });
  });

  group('InterludeDots 修复', () {
    test('chargeScale 单调蓄能至 1.0，不缩回 scaleMin', () {
      expect(InterludeDotsPolicy.chargeScale(0.0), InterludeDotsPolicy.scaleMin);
      expect(
        InterludeDotsPolicy.chargeScale(0.5),
        greaterThan(InterludeDotsPolicy.scaleMin),
      );
      expect(InterludeDotsPolicy.chargeScale(1.0), 1.0);
    });

    testWidgets('progress == null 且 disableAnimations 时不挂无限 ticker', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: InterludeDots(em: 24, color: Colors.white),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(InterludeDots), findsOneWidget);
    });
  });

  group('手势取消与零重建修复', () {
    testWidgets('IosEdgeSwipeBack 拖动取消不误触发返回，禁用时中止弹簧', (tester) async {
      int dismissCount = 0;
      bool enabled = true;
      late StateSetter outerSetState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                return IosEdgeSwipeBack(
                  enabled: enabled,
                  onDismiss: () => dismissCount++,
                  child: const SizedBox.expand(),
                );
              },
            ),
          ),
        ),
      );

      // 拖过 35%（45% > 35%）后取消，不应触发 onDismiss
      final g1 = await tester.startGesture(const Offset(10, 200));
      await g1.moveBy(const Offset(360, 0));
      await tester.pump();
      await g1.cancel();
      await tester.pumpAndSettle();
      expect(dismissCount, 0);

      // 松手触发退出弹簧途中禁用 enabled，不应触发 onDismiss
      final g2 = await tester.startGesture(const Offset(10, 200));
      await g2.moveBy(const Offset(300, 0));
      await tester.pump();
      await g2.up();
      await tester.pump(const Duration(milliseconds: 16));
      outerSetState(() => enabled = false);
      await tester.pumpAndSettle();
      expect(dismissCount, 0);
    });

    testWidgets('AppleCardPressable 首次按下不重挂载子组件', (tester) async {
      int inits = 0;
      int disposes = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppleCardPressable(
                onTap: () {},
                child: _MountCounter(
                  onInit: () => inits++,
                  onDispose: () => disposes++,
                ),
              ),
            ),
          ),
        ),
      );
      expect(inits, 1);
      expect(disposes, 0);

      await tester.tap(find.byType(AppleCardPressable));
      await tester.pumpAndSettle();
      expect(inits, 1);
      expect(disposes, 0);
    });

    testWidgets('AppleSwipeTrackRow 起滑/归位不重挂载，且取消拖动不误执行动作', (
      tester,
    ) async {
      int inits = 0;
      int disposes = 0;
      int removed = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppleSwipeTrackRow(
                onRemove: () => removed++,
                child: _MountCounter(
                  onInit: () => inits++,
                  onDispose: () => disposes++,
                ),
              ),
            ),
          ),
        ),
      );
      expect(inits, 1);

      final center = tester.getCenter(find.byType(AppleSwipeTrackRow));
      final gesture = await tester.startGesture(center);
      await gesture.moveBy(const Offset(-110, 0));
      await tester.pump();
      await gesture.cancel();
      await tester.pumpAndSettle();

      expect(removed, 0);
      expect(inits, 1);
      expect(disposes, 0);
    });

    testWidgets('TapPop 按压中途禁用自动恢复 scale=1.0', (tester) async {
      VoidCallback? onTap = () {};
      late StateSetter outerSetState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) {
                  outerSetState = setState;
                  return TapPop(
                    onTap: onTap,
                    child: const SizedBox(width: 60, height: 60),
                  );
                },
              ),
            ),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(TapPop)),
      );
      await tester.pump(const Duration(milliseconds: 60));
      outerSetState(() => onTap = null);
      await tester.pump();
      await gesture.up();

      final transform = tester.widget<Transform>(
        find.descendant(
          of: find.byType(TapPop),
          matching: find.byType(Transform),
        ),
      );
      expect(transform.transform.getMaxScaleOnAxis(), closeTo(1.0, 1e-4));
    });
  });

  group('ToastLayer 脉冲回弹与连续交叉淡入', () {
    testWidgets('重复弹出后脉冲最终回到 scale 1.0，连续消息不销毁胶囊', (tester) async {
      toastMsg.value = '';
      toastIcon.value = null;
      addTearDown(() {
        toastMsg.value = '';
        toastIcon.value = null;
      });

      await tester.pumpWidget(
        const MaterialApp(home: Stack(children: <Widget>[ToastLayer()])),
      );

      showToast('消息一');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final firstElem = tester.element(
        find.byKey(const ValueKey<String>('am-hud-pill')),
      );

      showToast('消息二');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final secondElem = tester.element(
        find.byKey(const ValueKey<String>('am-hud-pill')),
      );
      expect(identical(firstElem, secondElem), isTrue);

      final scaleTransition = tester.widget<ScaleTransition>(
        find
            .descendant(
              of: find.byType(AnimatedScale),
              matching: find.byType(ScaleTransition),
            )
            .last,
      );
      expect(scaleTransition.scale.value, closeTo(1.0, 1e-4));

      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('PlayerSheetTransition(source: null) 零重挂载与圆角裁切', () {
    testWidgets('跨过 p=0.99 边界不重挂载页面子树', (tester) async {
      final controller = AnimationController(
        vsync: const TestVSync(),
        value: 0.5,
      );
      addTearDown(controller.dispose);
      int inits = 0;
      int disposes = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: PlayerSheetTransition(
            progress: controller,
            source: null,
            target: const Rect.fromLTWH(0, 0, 400, 800),
            backdrop: Colors.black,
            reduced: false,
            background: const ColoredBox(color: Colors.blue),
            child: _MountCounter(
              onInit: () => inits++,
              onDispose: () => disposes++,
            ),
          ),
        ),
      );
      expect(inits, 1);

      controller.value = 0.995;
      await tester.pump();
      controller.value = 1.0;
      await tester.pump();
      controller.value = 0.6;
      await tester.pump();

      expect(inits, 1);
      expect(disposes, 0);
    });
  });

  group('IosSearchField 取消按钮平滑收拢', () {
    testWidgets('showCancel true→false 期间先保留文字渐隐再卸载', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      bool showCancel = true;
      late StateSetter outerSetState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                return IosSearchField(
                  controller: controller,
                  showCancel: showCancel,
                  onCancel: () {},
                );
              },
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('search-cancel-btn')), findsOneWidget);

      outerSetState(() => showCancel = false);
      await tester.pump(const Duration(milliseconds: 50));
      // 中途仍在平滑淡出，未一帧突隐
      expect(find.byKey(const ValueKey('search-cancel-btn')), findsOneWidget);

      await tester.pumpAndSettle();
      // 动画结束后彻底卸载
      expect(find.byKey(const ValueKey('search-cancel-btn')), findsNothing);
    });
  });

  group('NowPlaying 队列滚动返回主态与横屏按钮跟随进度', () {
    testWidgets('竖屏横屏按钮实时跟随 sheetProgress 变化', (tester) async {
      final state = AppState();
      state.db['m1'] = _song('m1', '晴天');
      state.setBook('m1');
      final player = PlayerService(state);
      final sheetProgress = AnimationController(
        vsync: const TestVSync(),
        value: 0.0,
      );
      addTearDown(() {
        sheetProgress.dispose();
        player.dispose();
        state.dispose();
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: NowPlaying(
            state: state,
            player: player,
            palette: CoverPalette.fallback,
            dark: true,
            sheetProgress: sheetProgress,
            onClose: () {},
          ),
        ),
      );
      await tester.pump();

      double buttonOpacity() {
        final op = tester.widget<Opacity>(
          find.ancestor(
            of: find.byKey(const Key('am-landscape-toggle')),
            matching: find.byType(Opacity),
          ).first,
        );
        return op.opacity;
      }

      expect(buttonOpacity(), 0.0);

      sheetProgress.value = 1.0;
      await tester.pump();
      expect(buttonOpacity(), 1.0);

      sheetProgress.value = 0.1;
      await tester.pump();
      expect(buttonOpacity(), 0.0);
    });

    testWidgets('队列历史视图切回主态后，主封面与歌名行保持完全可见', (tester) async {
      final state = AppState();
      state.db['m1'] = _song('m1', '晴天');
      state.setBook('m1');
      state.history.add(
        const HistoryEntry(
          id: 'm1',
          sourceId: 'kw',
          remoteId: '1',
          title: '晴天',
          artist: '周杰伦',
          cover: '',
          total: 1,
          ep: 1,
          atMillis: 1,
        ),
      );
      final player = PlayerService(state);
      addTearDown(() {
        player.dispose();
        state.dispose();
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: NowPlaying(
            state: state,
            player: player,
            palette: CoverPalette.fallback,
            dark: true,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 打开待播队列
      await tester.tap(find.byIcon(AppIcons.queue));
      await tester.pumpAndSettle();

      // 切到历史视图（会把 _queueHeaderOffset 推到 -168.0，使 queueTarget.opacity == 0）
      final historyBtn = find.text('历史');
      if (historyBtn.evaluate().isNotEmpty) {
        await tester.tap(historyBtn.first);
        await tester.pumpAndSettle();
      }

      // 切回主播放界面
      final npState = tester.state<NowPlayingState>(find.byType(NowPlaying));
      expect(npState.backToSong(), isTrue);
      await tester.pumpAndSettle();

      // 切回主态后，歌名行与封面层的 Opacity 都必须是 1.0
      final titleOpacities = tester
          .widgetList<Opacity>(
            find.ancestor(
              of: find.text('晴天').first,
              matching: find.byType(Opacity),
            ),
          )
          .map((o) => o.opacity)
          .toList();
      for (final a in titleOpacities) {
        expect(a, closeTo(1.0, 1e-3));
      }

      final artOpacities = tester
          .widgetList<Opacity>(
            find.ancestor(
              of: find.byKey(
                const ValueKey<String>('now-playing-artwork-switcher'),
              ),
              matching: find.byType(Opacity),
            ),
          )
          .map((o) => o.opacity)
          .toList();
      for (final a in artOpacities) {
        expect(a, closeTo(1.0, 1e-3));
      }
    });
  });

  group('MeiloDockTab 值相等缓存键修复', () {
    test('同长度但不同图标/文案的 Tab 集合哈希不同', () {
      const a = <MeiloDockTab>[
        MeiloDockTab(icon: Icons.home, label: '首页'),
        MeiloDockTab(icon: Icons.book, label: '听书'),
      ];
      const b = <MeiloDockTab>[
        MeiloDockTab(icon: Icons.home, label: '首页'),
        MeiloDockTab(icon: Icons.library_music, label: '音乐库'),
      ];
      expect(Object.hashAll(a), isNot(Object.hashAll(b)));
    });
  });
}
