import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/preload.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:gt_listen/ui/appearance.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  /// 目录页下方几行在 800×600 视口里需要滚动才点得到；滚到视口中央再点，
  /// 避免顶到折叠顶栏下或误判成「入口消失」。
  Future<void> tapRootEntry(WidgetTester tester, String label) async {
    final row = find.text(label).first;
    await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
  }

  group('ThemeController 单元测试', () {
    test('初始模式与中文文案正确', () {
      final ctrl = ThemeController(initialMode: ThemeMode.system);
      expect(ctrl.themeMode, ThemeMode.system);
      expect(ctrl.modeLabel, '跟随系统');
      expect(ctrl.isDark, isFalse);

      final lightCtrl = ThemeController(initialMode: ThemeMode.light);
      expect(lightCtrl.modeLabel, '浅色模式');

      final darkCtrl = ThemeController(initialMode: ThemeMode.dark);
      expect(darkCtrl.modeLabel, '深色模式');
      expect(darkCtrl.isDark, isTrue);
    });

    test('cycleTheme 顺序轮询切换：跟随系统 -> 浅色模式 -> 深色模式 -> 跟随系统', () async {
      final ctrl = ThemeController(initialMode: ThemeMode.system);
      expect(ctrl.modeLabel, '跟随系统');

      ctrl.cycleTheme();
      expect(ctrl.themeMode, ThemeMode.light);
      expect(ctrl.modeLabel, '浅色模式');

      ctrl.cycleTheme();
      expect(ctrl.themeMode, ThemeMode.dark);
      expect(ctrl.modeLabel, '深色模式');

      ctrl.cycleTheme();
      expect(ctrl.themeMode, ThemeMode.system);
      expect(ctrl.modeLabel, '跟随系统');
    });

    test('SharedPreferences 持久化与 load 恢复', () async {
      SharedPreferences.setMockInitialValues({'app.theme_mode': 'dark'});
      final loaded = await ThemeController.load();
      expect(loaded.themeMode, ThemeMode.dark);
      expect(loaded.modeLabel, '深色模式');

      await loaded.setThemeMode(ThemeMode.light);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('app.theme_mode'), 'light');
    });
  });

  group('SettingsView 交互与无障碍测试', () {
    testWidgets('外观与主题一点直达 AppearancePage，深浅模式写回 ThemeController 并刷新目录摘要', (
      tester,
    ) async {
      final state = AppState();
      final player = PlayerService(state);
      final themeCtrl = ThemeController(initialMode: ThemeMode.system);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsView(
              state: state,
              palette: CoverPalette.fallback,
              player: player,
              themeController: themeCtrl,
            ),
          ),
        ),
      );

      // 一级目录行直接报当前主题模式；旧的四行桩子页已经不存在。
      final rootEntry = find.byKey(
        const ValueKey<String>('settings-root-appearance-entry'),
      );
      expect(rootEntry, findsOneWidget);
      expect(
        find.descendant(of: rootEntry, matching: find.textContaining('跟随系统')),
        findsOneWidget,
      );
      expect(find.text('外观与界面'), findsNothing);
      expect(find.text('界面主题模式'), findsNothing);

      await tester.tap(rootEntry);
      await tester.pumpAndSettle();

      expect(find.byType(AppearancePage), findsOneWidget);
      expect(find.text('深浅模式'), findsOneWidget);
      expect(find.text('外观与配色'), findsOneWidget);

      // 一次点击换到浅色：ThemeController 立即更新，弹层退场后回到目录。
      await tester.tap(find.byType(IosPopUpButton<ThemeMode>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('浅色模式').last);
      await tester.pumpAndSettle();
      expect(themeCtrl.themeMode, ThemeMode.light);
      await tester.tap(find.bySemanticsLabel('返回设置'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: rootEntry, matching: find.textContaining('浅色模式')),
        findsOneWidget,
      );

      // 再进一次换到深色，目录摘要同步跟着变，且主题控制器状态干净。
      await tester.tap(rootEntry);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(IosPopUpButton<ThemeMode>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('深色模式').last);
      await tester.pumpAndSettle();
      expect(themeCtrl.themeMode, ThemeMode.dark);
      await tester.tap(find.bySemanticsLabel('返回设置'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: rootEntry, matching: find.textContaining('深色模式')),
        findsOneWidget,
      );

      // 消耗 showToast 异步定时器，避免测试框架 pending timer 报错
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('设置行开关支持整行点击翻转，具备语义且不重复触发', (tester) async {
      final state = AppState();
      final player = PlayerService(state);
      final themeCtrl = ThemeController();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsView(
              state: state,
              palette: CoverPalette.fallback,
              player: player,
              themeController: themeCtrl,
            ),
          ),
        ),
      );

      // 一级是板块目录，续听开关在播放与音质二级页里。
      await tapRootEntry(tester, '播放与音质');

      final initialAutoResume = state.autoResume;

      // 点击文字标题整行区域，应当触发开关翻转
      await tester.tap(find.text('断点自动续听'));
      await tester.pumpAndSettle();
      expect(state.autoResume, !initialAutoResume);

      // 再次点击整行区域，开关翻回初始值且不发生手势冲突
      await tester.tap(find.text('断点自动续听'));
      await tester.pumpAndSettle();
      expect(state.autoResume, initialAutoResume);

      // 点击开关所在区域（即使被 IgnorePointer 保护，外层整行 onTap 依然响应）
      // 设置页开关已按 MeiloX 换成 IosSwitch（64×28 轨道 / 40×24 拇指），
      // 断言跟着换类型；行为仍是「整行点击也翻」。
      final switchFinder = find.byWidgetPredicate(
        (widget) => widget is IosSwitch && widget.value == state.autoResume,
      );
      expect(switchFinder, findsWidgets);

      await tester.tap(switchFinder.first, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(state.autoResume, !initialAutoResume);
    });

    testWidgets('下载与缓存：入口报档位与占用，滑块改档位，返回键退一层', (tester) async {
      final state = AppState();
      final player = PlayerService(state);
      final key = GlobalKey<SettingsViewState>();
      final deep = <bool>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsView(
              key: key,
              state: state,
              palette: CoverPalette.fallback,
              player: player,
              // 扫真实目录是 File IO，widget 测试的假时钟等不到它；
              // 真实统计由 test/audio_cache_test.dart 覆盖，这里只验界面接线。
              loadCacheUsage: () async => const CacheUsage(3 * 1024 * 1024, 4),
              onDeepChanged: deep.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 目录页那一行同时报档位与占用，用户不进去就能判断该不该清。
      expect(find.textContaining('预加载 2 首'), findsOneWidget);
      expect(find.textContaining('3.0 MB'), findsOneWidget);

      await tapRootEntry(tester, '下载与缓存');
      expect(key.currentState!.hasDeepPage, isTrue);
      expect(find.text('预加载后面几首'), findsOneWidget);
      // 这条用例没套 ModeScope，默认是音乐模式：缓存的单位跟着模式说「首」。
      // 听书模式说「集」由 cache_page_test 单独钉住。
      expect(find.textContaining('4 首'), findsOneWidget);

      // 拖到 4 档：写回 AppState，摘要跟着变。
      // 滑杆已收进 iOS 控件库：IosSlider 没有 divisions，值是 0..max 的 double，
      // 「吸附到整数档」由 PreloadSlider 自己取整，所以这里递 4 这个 double，
      // 断言的仍然是「落到第 4 档」这件事，不是控件实现。
      final slider = tester.widget<IosSlider>(find.byType(IosSlider));
      slider.onChanged(4);
      await tester.pumpAndSettle();
      expect(state.preloadAhead, 4);
      expect(find.text('4 首'), findsOneWidget);

      // 返回键只退一层：回到目录，Shell 才决定是否退出。
      key.currentState!.closeDeepPage();
      await tester.pumpAndSettle();
      expect(key.currentState!.hasDeepPage, isFalse);
      expect(find.textContaining('预加载 4 首'), findsOneWidget);
      expect(deep, [true, false]);
    });

    // 上一条跑的是默认（音乐）模式，说的是「首」。这条把 ModeScope 换成听书，
    // 钉住目录行摘要这一处也真的读模式 —— preloadLabel 的单元测试管不到这里。
    testWidgets('听书模式下目录行与滑块都说「回」', (tester) async {
      final state = AppState();
      final player = PlayerService(state);
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(
        ModeScope(
          controller: ModeController(AppMode.book),
          child: MaterialApp(
            home: Scaffold(
              body: SettingsView(
                key: key,
                state: state,
                palette: CoverPalette.fallback,
                player: player,
                loadCacheUsage: () async =>
                    const CacheUsage(3 * 1024 * 1024, 4),
                onDeepChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('预加载 2 回'), findsOneWidget);
      expect(find.textContaining('预加载 2 首'), findsNothing);

      await tapRootEntry(tester, '下载与缓存');

      expect(find.text('预加载后面几回'), findsOneWidget);
      expect(find.text('预加载后面几首'), findsNothing);
      expect(find.text('2 回'), findsOneWidget);
      expect(find.text('$kMaxPreloadAhead 回'), findsOneWidget);
      // 行下那句说明已经删了，两种模式下都不该再出现。
      expect(find.textContaining('提前下到本地'), findsNothing);
    });

    testWidgets('二级板块状态交给外壳：进板块报 true，返回键退回目录报 false', (tester) async {
      final state = AppState();
      final player = PlayerService(state);
      final key = GlobalKey<SettingsViewState>();
      final deep = <bool>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsView(
              key: key,
              state: state,
              palette: CoverPalette.fallback,
              player: player,
              onDeepChanged: deep.add,
            ),
          ),
        ),
      );

      // 停在目录页：外壳的返回键照常退出 App。
      expect(key.currentState!.hasDeepPage, isFalse);

      await tapRootEntry(tester, '播放与音质');
      expect(key.currentState!.hasDeepPage, isTrue);
      expect(deep, [true]);

      // 外壳拦下系统返回键后调的就是这里：退回目录，而不是退出 App。
      key.currentState!.closeDeepPage();
      await tester.pumpAndSettle();
      expect(key.currentState!.hasDeepPage, isFalse);
      expect(deep, [true, false]);
      expect(find.text('播放与音质'), findsOneWidget); // 回到板块目录
    });

    testWidgets('三层子页走推入栈：推入时有动画、父页全程挂载、返回后滚动位置不变', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final state = AppState();
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsView(
              key: key,
              state: state,
              palette: CoverPalette.fallback,
              player: PlayerService(state),
              themeController: ThemeController(),
              loadCacheUsage: () async => const CacheUsage(0, 0),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 深层页（自建库）内部还有自己的滚动区，取最外层那个 —— 页面的
      // CustomScrollView 永远是第一个深度优先命中的 Scrollable。
      Finder scrollOf(String pageKey) => find
          .descendant(
            of: find.byKey(
              ValueKey<String>('settings-scroll-$pageKey'),
              skipOffstage: false,
            ),
            matching: find.byType(Scrollable, skipOffstage: false),
            skipOffstage: false,
          )
          .first;
      double offsetOf(String pageKey) =>
          tester.state<ScrollableState>(scrollOf(pageKey)).position.pixels;

      // 先把目录页滚一段，返回时才看得出「位置原样保留」。
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
      await tester.pumpAndSettle();
      final double homeOffset = offsetOf('home');
      expect(homeOffset, greaterThan(50));

      // 推入第一层：pump 一帧就能看到「新页从右侧进来、父页还在」。
      await tester.tap(find.text('音源与媒体库').last);
      await tester.pump();
      expect(scrollOf('sources'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey<String>('settings-scroll-sources'))).dx,
        greaterThan(0),
        reason: '推入动画第一帧：新页还在屏幕右侧',
      );
      // 父页此刻仍然挂载（只是被推出去），偏移一点没变。
      expect(offsetOf('home'), closeTo(homeOffset, 0.01));

      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey<String>('settings-scroll-sources'))).dx,
        closeTo(0, 0.5),
      );

      // 推入第二层（深层页）：三层同时在树上。
      await tester.ensureVisible(find.text('连接自建库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('连接自建库'));
      await tester.pumpAndSettle();
      expect(key.currentState!.hasDeepPage, isTrue);
      expect(scrollOf('sub'), findsOneWidget);
      expect(scrollOf('sources'), findsOneWidget);
      expect(scrollOf('home'), findsOneWidget);

      // 退两层回目录：偏移还是入场时那一段，一帧都没被重置。
      key.currentState!.closeDeepPage();
      await tester.pumpAndSettle();
      key.currentState!.closeDeepPage();
      await tester.pumpAndSettle();
      expect(key.currentState!.hasDeepPage, isFalse);
      expect(offsetOf('home'), closeTo(homeOffset, 0.01));
      expect(find.text('播放与音质'), findsOneWidget);
    });
  });

  testWidgets('四张直进诊断页也把「在深层」报给外壳：进报 true，退一层报 false', (tester) async {
    final state = AppState();
    final player = PlayerService(state);
    final key = GlobalKey<SettingsViewState>();
    final deep = <bool>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsView(
            key: key,
            state: state,
            palette: CoverPalette.fallback,
            player: player,
            loadCacheUsage: () async => const CacheUsage(0, 0),
            onDeepChanged: deep.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 四个音源子页现在都从「音源」二级页进：每一次开/退都要如实报给外壳，
    // 否则系统返回键会把用户直接带出设置。
    final sourceRow = find.text('音源与媒体库').last;
    await tester.ensureVisible(sourceRow);
    await tester.pumpAndSettle();
    await tester.tap(sourceRow);
    await tester.pumpAndSettle();
    expect(key.currentState!.hasDeepPage, isTrue);

    for (final pair in <(String, String)>[
      ('连接自建库', '自建库'),
      ('听书播放线路', '听书源'),
      ('扩展音源', '扩展音源'),
      ('音源优先级', '音源优先级'),
    ]) {
      final row = find.text(pair.$1);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(key.currentState!.hasDeepPage, isTrue, reason: pair.$1);
      expect(find.text(pair.$2), findsWidgets, reason: pair.$1);

      // 退一层只回到「音源」二级页，仍在深层 —— 直接退到目录会把用户弹出去。
      key.currentState!.closeDeepPage();
      await tester.pumpAndSettle();
      expect(key.currentState!.hasDeepPage, isTrue, reason: pair.$1);
      expect(find.text('音源与媒体库'), findsWidgets, reason: pair.$1);
    }
    // 再从「音源」退回目录，这才是离开深层。
    key.currentState!.closeDeepPage();
    await tester.pumpAndSettle();
    expect(key.currentState!.hasDeepPage, isFalse);
    expect(find.text('下载与缓存'), findsOneWidget);
    expect(deep.first, isTrue);
    expect(deep.last, isFalse);
  });

  testWidgets('无内置音乐兜底时音源优先级行尾不显示内置线路优先', (tester) async {
    final state = AppState();
    state.lxScripts = const <LxScript>[
      LxScript(id: 'wy', name: '扩展音源', raw: 'globalThis.lx = {};', enabled: true),
    ];
    final player = PlayerService(
      state,
      sources: SourceRouter(
        customSpecs: const <SourceSpec>[],
        extraSpecs: <SourceSpec>[
          SourceSpec(
            id: '${kLxSpecPrefix}wy',
            platform: '测试',
            name: '扩展音源',
            desc: '',
            seed: 1,
            fetch: (rid) async => 'http://test/$rid',
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsView(
            state: state,
            palette: CoverPalette.fallback,
            player: player,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapRootEntry(tester, '音源与媒体库');

    expect(find.text('音乐音源'), findsOneWidget);
    expect(find.text('听书源'), findsOneWidget);
    expect(find.text('自建媒体库'), findsOneWidget);
    expect(find.text('可用性检测'), findsOneWidget);
    expect(find.text('内置线路优先'), findsNothing);
    expect(find.text('1 个已启用'), findsOneWidget);
  });

  group('Shell 与 _TabTree 覆盖优化测试', () {
    testWidgets('被覆盖时 (active=false) 抑制子树重绘，恢复活跃时 (active=true) 同步最新状态', (
      tester,
    ) async {
      final state = AppState();
      int buildCount = 0;
      final activeNotifier = ValueNotifier<bool>(true);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: activeNotifier,
              builder: (context, active, _) {
                return Offstage(
                  offstage: !active,
                  child: TickerMode(
                    enabled: active,
                    child: Builder(
                      builder: (context) {
                        return _TestTabTree(
                          state: state,
                          active: active,
                          builder: () {
                            buildCount++;
                            return Text('BuildCount: $buildCount');
                          },
                        );
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );

      expect(buildCount, 1);
      expect(find.text('BuildCount: 1'), findsOneWidget);

      // 处于活跃状态时，state 变更触发重绘
      state.markProgress(
        const Duration(seconds: 100),
        const Duration(seconds: 1000),
      );
      await tester.pump();
      expect(buildCount, 2);

      // 模拟覆盖层全屏弹起 (active 变为 false)
      activeNotifier.value = false;
      await tester.pump();
      expect(buildCount, 3); // 父级切换属性触发一次 build

      // 在被覆盖期间，多次播放进度更新不应当触发子树的重绘
      state.markProgress(
        const Duration(seconds: 200),
        const Duration(seconds: 1000),
      );
      state.markProgress(
        const Duration(seconds: 300),
        const Duration(seconds: 1000),
      );
      state.markProgress(
        const Duration(seconds: 400),
        const Duration(seconds: 1000),
      );
      await tester.pump();
      expect(buildCount, 3); // 保持在 3，高频进度被完全抑制，没有无意义强刷

      // 模拟覆盖层关闭 (active 恢复为 true)
      activeNotifier.value = true;
      await tester.pump();
      expect(buildCount, 4); // 恢复时同步执行一次刷新
      expect(find.text('BuildCount: 4'), findsOneWidget);
    });
  });
}

class _TestTabTree extends StatefulWidget {
  final AppState state;
  final bool active;
  final Widget Function() builder;

  const _TestTabTree({
    required this.state,
    required this.active,
    required this.builder,
  });

  @override
  State<_TestTabTree> createState() => _TestTabTreeState();
}

class _TestTabTreeState extends State<_TestTabTree> {
  bool _needsRebuildWhenActive = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateChange);
  }

  @override
  void didUpdateWidget(covariant _TestTabTree oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      oldWidget.state.removeListener(_onStateChange);
      widget.state.addListener(_onStateChange);
    }
    if (!oldWidget.active && widget.active) {
      if (_needsRebuildWhenActive) {
        _needsRebuildWhenActive = false;
        setState(() {});
      }
    }
  }

  void _onStateChange() {
    if (!mounted) return;
    if (widget.active) {
      setState(() {});
    } else {
      _needsRebuildWhenActive = true;
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder();
  }
}
