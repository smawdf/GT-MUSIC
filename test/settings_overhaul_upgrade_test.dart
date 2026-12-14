import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/audio_eq.dart';
import 'package:gt_listen/core/liquid_glass.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/listening_stats.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/appearance.dart';
import 'package:gt_listen/ui/cache_page.dart';
import 'package:gt_listen/ui/data_page.dart';
import 'package:gt_listen/ui/eq_page.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stage 2「设置层级清理 + 旗舰均衡器 + 外观/底栏 + 完整缓存 + 数据与备份」的契约。
///
/// 这一批改动的共同点是「看着像换了个版式，实际上动了真值」：EQ 主开关要记住
/// 上次预设与自定义曲线、三种风格方案要真的写进皮肤与全局读口、缓存预算/预加载
/// 只在 Wi-Fi、数据页的备份与恢复默认要不碰用户内容。每一条都单独钉住，改坏了
/// 界面上看不出来，只有断言会红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    kGlassRefraction = kDefaultGlassRefraction;
    kGlassTransparency = kDefaultGlassTransparency;
    kGlassHiTrans = true;
    AudioCache.maxBudgetBytes = AudioCache.budgetBytes;
  });

  tearDown(() {
    kGlassRefraction = kDefaultGlassRefraction;
    kGlassTransparency = kDefaultGlassTransparency;
    kGlassHiTrans = true;
    AudioCache.maxBudgetBytes = AudioCache.budgetBytes;
  });

  /// 设置栈比 600dp 的默认测试视口长得多：把画布拉到 900×2600，
  /// 这样就不必为了「点得到」而 ensureVisible —— 那个调用会把目标行顶到
  /// 列表最上沿，正好压在折叠顶栏的遮罩底下（设置页与外观页都有这层顶栏）。
  void useTallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget settingsHost({
    required AppState state,
    GlobalKey<SettingsViewState>? key,
    ThemeController? themeController,
    SkinController? skin,
    Future<CacheUsage> Function()? loadCoverUsage,
    Future<CacheUsage> Function()? loadLyricUsage,
  }) {
    final app = MaterialApp(
      home: Scaffold(
        body: SettingsView(
          key: key,
          state: state,
          palette: CoverPalette.fallback,
          player: PlayerService(state),
          themeController: themeController ?? ThemeController(),
          loadCacheUsage: () async => const CacheUsage(0, 0),
          loadCoverUsage: loadCoverUsage,
          loadLyricUsage: loadLyricUsage,
        ),
      ),
    );
    return skin == null ? app : SkinScope(controller: skin, child: app);
  }

  // ── ① 目录页 EQ 入口 + 旗舰均衡器页 ────────────────────────────────────
  group('目录页状态摘要', () {
    testWidgets('账号/音源管理摘要左对齐，EQ 关而音量平衡开时行尾写「均衡关」', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      state.markSoundCheck(true);
      await tester.pumpWidget(settingsHost(state: state));
      await tester.pumpAndSettle();

      // 均衡器关 + 音量平衡开：行尾不能再说「关闭」（那是两种都关时的文案）。
      expect(state.eqEnabled, isFalse);
      expect(state.soundCheck, isTrue);
      final eqEntry = find.byKey(
        const ValueKey<String>('settings-root-eq-entry'),
      );
      expect(
        find.descendant(of: eqEntry, matching: find.text('均衡关')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: eqEntry, matching: find.text('关闭')),
        findsNothing,
      );

    });

    testWidgets('状态灯后的摘要文字靠左，不浮到行中间', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      state.markSoundCheck(true);
      state.lxScripts = List<LxScript>.unmodifiable(
        List<LxScript>.generate(
          13,
          (i) => LxScript(
            id: 'script-$i',
            name: '扩展音源 $i',
            raw: 'return {};',
          ),
        ),
      );
      await tester.pumpWidget(settingsHost(state: state));
      await tester.pumpAndSettle();

      // 目录页两行带状态灯的摘要都是 Row(LED, 6dp, Expanded(subtitle))；
      // AnimatedSwitcher 的 centerLeft 布局保证摘要贴左而不是浮到行中间。
      const summary = '13/13 个扩展音源已启用';
      final caption = find.text(summary);
      expect(caption, findsOneWidget);
      final row = find.ancestor(
        of: caption,
        matching: find.byType(IosListRow),
      );
      final subtitleRect = tester.getRect(caption);
      final rowRect = tester.getRect(row);
      expect(
        subtitleRect.left - rowRect.left,
        lessThan(rowRect.width / 2),
        reason: '摘要必须贴近左侧状态灯，不能浮在行中间',
      );
    });
  });

  group('均衡器', () {
    testWidgets('目录页「听歌与播放」段直接有均衡器入口，点开就是 EqPage 与实时曲线', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      await tester.pumpWidget(settingsHost(state: state));
      await tester.pumpAndSettle();

      expect(find.text('听歌与播放'), findsOneWidget);
      final entry = find.byKey(
        const ValueKey<String>('settings-root-eq-entry'),
      );
      expect(entry, findsOneWidget);
      expect(
        find.descendant(of: entry, matching: find.text('均衡器与音效')),
        findsOneWidget,
      );
      // 副标报音量平衡的开/关，行尾报当前预设，不点进去也知道 EQ 现在是关着的。
      expect(
        find.descendant(
          of: entry,
          matching: find.text('5 段均衡 · 音量平衡关'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: entry, matching: find.text('关闭')),
        findsOneWidget,
      );

      await tester.tap(entry);
      await tester.pumpAndSettle();

      expect(find.byType(EqPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('eq-master-switch')),
        findsOneWidget,
      );
      // 音量平衡已收进 EqPage，不再藏在播放页里。
      expect(
        find.byKey(const ValueKey<String>('settings-sound-check-switch')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('eq-curve-card')),
        findsOneWidget,
      );
      // 5 根竖向数轴推子一根不少（audio_eq_soundcheck_test 也锁着这个数）。
      expect(find.byType(EqBandFader), findsNWidgets(kEqBandCount));
      expect(find.text('5 段均衡调节'), findsOneWidget);
      expect(find.text('5 段频响调节'), findsNothing);
    });

    testWidgets('主开关：关掉记住自定义 5 段，打开原样恢复；曲线卡两种状态都在', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      state.markEqPreset('jazz');
      state.markEqBands(const <double>[3, 1, -2, 2, 4]);
      expect(state.eqPreset, EqPreset.custom.id);
      expect(state.eqEnabled, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: EqPage(state: state)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('启用均衡器'), findsOneWidget);
      expect(find.text('当前：自定义'), findsOneWidget);
      final master = tester.widget<IosSwitch>(
        find.descendant(
          of: find.byKey(const ValueKey<String>('eq-master-switch')),
          matching: find.byType(IosSwitch),
        ),
      );
      expect(master.value, isTrue);

      await tester.tap(find.text('启用均衡器'));
      await tester.pumpAndSettle();

      expect(state.eqEnabled, isFalse);
      expect(state.eqPreset, EqPreset.off.id);
      expect(state.eqLastPreset, EqPreset.custom.id);
      expect(find.text('已关闭，打开后恢复上次预设'), findsOneWidget);
      // 关掉之后曲线还在（退成灰阶），5 根推子也还在，只是不生效。
      expect(
        find.byKey(const ValueKey<String>('eq-curve-card')),
        findsOneWidget,
      );
      expect(find.byType(EqBandFader), findsNWidgets(kEqBandCount));
      // 预设行仍然全员在场，且带一句人话副标。
      expect(find.text('增强低频下潜与鼓点力量'), findsOneWidget);
      expect(find.text('突出中频人声与清晰度'), findsOneWidget);

      await tester.tap(find.text('启用均衡器'));
      await tester.pumpAndSettle();

      expect(state.eqEnabled, isTrue);
      expect(state.eqPreset, EqPreset.custom.id);
      expect(state.eqBands, <double>[3, 1, -2, 2, 4]);
      expect(find.text('当前：自定义'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('点 dB 药丸把单段归零，且不会顺手改掉别的段', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      state.markEqPreset('bassBoost');
      expect(state.eqBands[0], 7);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: EqPage(state: state)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final band0 = find.byKey(const ValueKey<String>('eq-band-0'));
      await tester.tap(
        find.descendant(of: band0, matching: find.text('+7.0 dB')),
      );
      await tester.pumpAndSettle();

      expect(state.eqBands[0], 0);
      // 其余四段保持原样（低音增强是 7/5/2/0/0）。
      expect(state.eqBands[1], 5);
      expect(state.eqBands[2], 2);
      expect(state.eqPreset, EqPreset.custom.id);

      await tester.pump(const Duration(seconds: 3));
    });
  });

  // ── ② 外观页：风格方案 / 底栏材质预览 / 两个底栏开关 / 封面环境光 ────────
  group('外观页', () {
    testWidgets('三段分组 + 交互式预览 + 两个玻璃滑块 + 底栏开关', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final skin = SkinController();
      addTearDown(skin.dispose);

      await tester.pumpWidget(
        MaterialApp(home: AppearancePage(state: state, skin: skin)),
      );
      await tester.pumpAndSettle();

      // 一键质感方案 / 细节与切换动效两组已移除，只保留三段。
      expect(find.text('一键质感方案'), findsNothing);
      expect(find.text('细节与切换动效'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('appearance-scene-clear')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('appearance-scene-balanced')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('appearance-scene-prism')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('appearance-bar-preview')),
        findsOneWidget,
      );

      final refractionRow = find.byKey(
        const ValueKey<String>('appearance-glass-refraction'),
      );
      final transparencyRow = find.byKey(
        const ValueKey<String>('appearance-glass-transparency'),
      );
      expect(refractionRow, findsOneWidget);
      expect(transparencyRow, findsOneWidget);
      expect(find.text('玻璃立体光泽'), findsOneWidget);
      expect(find.text('玻璃通透度'), findsOneWidget);
      expect(find.text('静态背景（省电）'), findsOneWidget);
      // 磨砂 / 纯色三段与重复的布尔子开关都已移除（「纯色」仍出现在
      // 主题风格菜单里，所以按旧分段的 Key 判断，不做全页文字匹配）。
      expect(
        find.byKey(const ValueKey<String>('appearance-bar-material')),
        findsNothing,
      );
      expect(find.text('底栏与播放条材质'), findsNothing);
      expect(find.text('折射与色散'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('appearance-liquid-glass-row')),
        findsOneWidget,
      );

      // 三段分组顺序固定；玻璃滑块与高透玻璃行在「播放页视觉」之前，
      // 环境光晕/静态背景则收在「播放页视觉」里。
      final colY = tester.getTopLeft(find.text('外观与配色')).dy;
      final dockY = tester.getTopLeft(find.text('底部导航与玻璃质感')).dy;
      final playerY = tester.getTopLeft(find.text('播放页视觉')).dy;
      expect(colY, lessThan(dockY));
      expect(dockY, lessThan(playerY));
      final sliderY = tester.getTopLeft(refractionRow).dy;
      final liquidY = tester.getTopLeft(
        find.byKey(const ValueKey<String>('appearance-liquid-glass-row')),
      ).dy;
      expect(sliderY, lessThan(playerY), reason: '玻璃滑块该在播放页视觉之前');
      expect(liquidY, lessThan(playerY), reason: '高透玻璃行该在播放页视觉之前');
      final ambientY = tester.getTopLeft(
        find.byKey(const ValueKey<String>('appearance-ambient-breath')),
      ).dy;
      final meshY = tester.getTopLeft(
        find.byKey(const ValueKey<String>('appearance-mesh-static')),
      ).dy;
      expect(ambientY, greaterThan(playerY));
      expect(meshY, greaterThan(playerY));

      // ① 玻璃滑块直接写皮肤与全局读口，并实时刷新百分比读数。
      final refractionSlider = tester.widget<IosSlider>(
        find.descendant(
          of: refractionRow,
          matching: find.byType(IosSlider),
        ),
      );
      refractionSlider.onChanged(0.42);
      await tester.pumpAndSettle();
      expect(skin.glassRefraction, 0.42);
      expect(kGlassRefraction, 0.42);
      expect(
        find.descendant(of: refractionRow, matching: find.text('42%')),
        findsOneWidget,
      );

      final transparencySlider = tester.widget<IosSlider>(
        find.descendant(
          of: transparencyRow,
          matching: find.byType(IosSlider),
        ),
      );
      transparencySlider.onChanged(0.73);
      await tester.pumpAndSettle();
      expect(skin.glassTransparency, 0.73);
      expect(kGlassTransparency, 0.73);
      expect(
        find.descendant(of: transparencyRow, matching: find.text('73%')),
        findsOneWidget,
      );

      // ② 两个底栏开关。
      expect(skin.dockAutoCollapse, isTrue);
      await tester.tap(
        find.byKey(const ValueKey<String>('appearance-dock-auto-collapse')),
      );
      await tester.pumpAndSettle();
      expect(skin.dockAutoCollapse, isFalse);

      expect(skin.showDockLabels, isTrue);
      await tester.tap(
        find.byKey(const ValueKey<String>('appearance-dock-labels')),
      );
      await tester.pumpAndSettle();
      expect(skin.showDockLabels, isFalse);

      // ③ 封面边缘光晕开关写回 AppState。
      expect(state.ambientBreath, isTrue);
      await tester.tap(find.text('封面边缘光晕'));
      await tester.pumpAndSettle();
      expect(state.ambientBreath, isFalse);

      await tester.pump(const Duration(seconds: 3));
    });
  });
  // ── ③ 设置 → 外观与主题（目录行一点直达 AppearancePage） ────────────────
  group('设置 · 外观与主题', () {
    testWidgets('目录行直接推 AppearancePage，没有四行桩子页，玻璃滑块在那边', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final theme = ThemeController();
      final skin = SkinController(glassRefraction: 0.83, glassTransparency: 0.12);
      addTearDown(skin.dispose);
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(
        settingsHost(state: state, key: key, skin: skin, themeController: theme),
      );
      await tester.pumpAndSettle();

      final entry = find.byKey(
        const ValueKey<String>('settings-root-appearance-entry'),
      );
      expect(entry, findsOneWidget);
      expect(
        find.descendant(of: entry, matching: find.text('外观与主题')),
        findsOneWidget,
      );
      // 行尾摘要报当前主题模式，用户不点进去也知道现在是浅/深/跟随系统。
      expect(
        find.descendant(of: entry, matching: find.textContaining('跟随系统')),
        findsOneWidget,
      );
      // 旧版「外观与界面」那四行桩子页已彻底删掉。
      expect(find.text('外观与界面'), findsNothing);
      expect(find.text('高级外观与主题定制'), findsNothing);
      expect(find.text('界面主题模式'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('settings-appearance-bar-material')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-appearance-glass-summary')),
        findsNothing,
      );

      // 一次点击直达独立外观页：没有中间层，设置栈也没进入深层。
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byType(AppearancePage), findsOneWidget);
      expect(key.currentState!.hasDeepPage, isFalse);
      expect(
        find.byKey(const ValueKey<String>('appearance-glass-refraction')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('appearance-glass-transparency')),
        findsOneWidget,
      );
      // 旧桩子页里的四行都不该跟着出现。
      expect(find.text('高级外观与主题定制'), findsNothing);
      expect(find.text('界面主题模式'), findsNothing);

      await tester.pump(const Duration(seconds: 3));
    });
  });

  // ── ④ 设置 → 播放与音质 / 歌词显示（独立歌词页） ────────────────────────
  group('设置 · 播放与音质 / 歌词显示', () {
    testWidgets('播放页四段分组，EQ/音量平衡/Wi-Fi/歌词/暂停历史都已迁出', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('播放与音质'));
      await tester.pumpAndSettle();

      for (final header in <String>[
        '播放与切歌',
        '输出与定时',
        '音质与移动网络',
      ]) {
        expect(find.text(header), findsOneWidget, reason: '缺了分组标题「$header」');
      }
      // 已经搬到别处的控件不能再出现在这里。
      for (final k in <String>[
        'eq-master-switch',
        'settings-eq-entry',
        'settings-sound-check-switch',
        'settings-download-wifi-preload',
        'settings-wifi-only-preload',
        'settings-lyric-trans',
        'settings-lyric-romaji',
        'settings-lyric-simplified',
        'settings-lyric-offset-reset',
        'settings-pause-history',
      ]) {
        expect(find.byKey(ValueKey<String>(k)), findsNothing, reason: '$k 不该在播放页');
      }
      expect(find.text('仅在 Wi-Fi 下预加载'), findsNothing);
      expect(find.text('显示歌词翻译'), findsNothing);
      expect(find.text('暂停记录听歌历史'), findsNothing);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('独立歌词页三段分组，翻译/罗马音/转简体/偏移重置都在并写回 state', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      state.markLyricOffset(1200);
      state.markLyricOffsetForRid('wy:1', 400);
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('歌词显示'));
      await tester.pumpAndSettle();

      for (final header in <String>['样式与排版', '语言与辅助', '时间轴校准']) {
        expect(find.text(header), findsOneWidget, reason: '缺了分组标题「$header」');
      }
      for (final k in <String>[
        'settings-lyric-trans',
        'settings-lyric-romaji',
        'settings-lyric-simplified',
        'settings-lyric-offset-reset',
      ]) {
        expect(find.byKey(ValueKey<String>(k)), findsOneWidget, reason: '缺了 $k');
      }
      // Wi-Fi 预加载不在这页。
      expect(find.text('仅在 Wi-Fi 下预加载'), findsNothing);

      // 翻译默认开 → 点一下关掉，并写回 state。
      expect(state.showLyricTranslation, isTrue);
      await tester.tap(find.text('显示歌词翻译'));
      await tester.pumpAndSettle();
      expect(state.showLyricTranslation, isFalse);

      // 罗马音默认关 → 点一下开。
      expect(state.showLyricRomaji, isFalse);
      await tester.tap(find.text('显示罗马音'));
      await tester.pumpAndSettle();
      expect(state.showLyricRomaji, isTrue);

      // 偏移重置：全局与按曲一起清零。
      expect(state.lyricOffsetMs, 1200);
      expect(state.lyricOffsetForRid('wy:1'), 400);
      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(state.lyricOffsetMs, 0);
      expect(state.lyricOffsetForRid('wy:1'), 0);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('播放页里「单曲」取代了听书味的「单回」', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final key = GlobalKey<SettingsViewState>();
      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('播放与音质'));
      await tester.pumpAndSettle();

      expect(find.text('单曲'), findsOneWidget);
      expect(find.text('单回'), findsNothing);
    });
  });

  // ── ⑤ 设置 → 下载与缓存（预算 + Wi-Fi 预加载 + 封面/歌词缓存） ───────────
  group('设置 · 下载与缓存', () {
    testWidgets('缓存上限五档可选，Wi-Fi 预加载与两块附属缓存都在', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(
        settingsHost(
          state: state,
          key: key,
          loadCoverUsage: () async => const CacheUsage(2048, 3),
          loadLyricUsage: () async => const CacheUsage(4096, 2),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('下载与缓存'));
      await tester.pumpAndSettle();

      // 既有契约：预加载滑杆与音频缓存占用行都还在。
      expect(find.byType(PreloadSlider), findsOneWidget);
      expect(find.byType(CacheUsageRow), findsOneWidget);

      expect(
        find.byKey(const ValueKey<String>('settings-download-wifi-preload')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-cache-budget')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('cache-clear-cover')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('cache-clear-lyric')),
        findsOneWidget,
      );

      // 两块附属缓存的实时占用（假数据由 SettingsView 注入）。
      expect(find.textContaining('3 张'), findsOneWidget);
      expect(find.textContaining('2 首 · 4 KB'), findsOneWidget);

      // 预算默认 512 MB；弹层里选 1 GB，落到 1024 并把字节数同步给缓存层。
      expect(state.audioCacheBudgetMb, 512);
      final budgetRow = find.byKey(
        const ValueKey<String>('settings-cache-budget'),
      );
      expect(
        find.descendant(of: budgetRow, matching: find.text('512 MB')),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: budgetRow, matching: find.byType(IosPopUpButton<int>)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 GB').last);
      await tester.pumpAndSettle();
      expect(state.audioCacheBudgetMb, 1024);
      expect(AudioCache.maxBudgetBytes, 1024 << 20);

      // Wi-Fi 预加载：与播放页同一个值。
      expect(state.wifiOnlyPreload, isFalse);
      await tester.tap(find.text('仅在 Wi-Fi 下预加载'));
      await tester.pumpAndSettle();
      expect(state.wifiOnlyPreload, isTrue);

      await tester.pump(const Duration(seconds: 3));
    });
  });

  // ── ⑥ 设置 → 数据与隐私（文件备份 / 隐私镜像 / 恢复默认） ────────────────
  group('设置 · 数据与隐私', () {
    testWidgets('文件导出与文件导入入口都在，备份卡仍报剪贴板两条', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('数据与隐私'));
      await tester.pumpAndSettle();

      expect(find.byType(BackupCard), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('data-export-file')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('data-import-file')),
        findsOneWidget,
      );
      expect(find.text('导出到文件'), findsOneWidget);
      expect(find.text('从文件恢复'), findsOneWidget);
      // 剪贴板那两条原样保留。
      expect(find.text('备份设置与数据'), findsOneWidget);
      expect(find.text('恢复设置与数据'), findsOneWidget);
      expect(find.text('清空收听历史'), findsOneWidget);
    });

    testWidgets('曲库口径：收藏内容 / 会话曲库 / 清空听歌统计，并真的清空账本', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final key = GlobalKey<SettingsViewState>();

      // 先往「音乐回忆」账本里写一条，清空那一行才会亮起来。
      await ListeningStatsStore().recordPlay(
        bookId: 'wy:1',
        title: '测试曲目',
        artist: '测试歌手',
        seconds: 30,
      );
      expect((await ListeningStatsStore().load()).length, 1);

      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('数据与隐私'));
      await tester.pumpAndSettle();

      // 内容中性的说法：不再有「书架收藏 / 本次书库」。
      expect(find.text('收藏内容'), findsOneWidget);
      expect(find.text('会话曲库'), findsOneWidget);
      expect(find.text('书架收藏'), findsNothing);
      expect(find.text('本次书库'), findsNothing);

      final statsRow = find.byKey(const ValueKey<String>('data-clear-stats'));
      expect(statsRow, findsOneWidget);
      expect(
        find.descendant(of: statsRow, matching: find.text('清空听歌统计')),
        findsOneWidget,
      );
      // 有记录时报条数，而不是「暂无」。
      expect(
        find.text('共 1 条记录，清空后将重新统计'),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(of: statsRow, matching: find.text('清空')),
      );
      await tester.pumpAndSettle();
      expect(find.text('清空听歌统计？'), findsOneWidget);

      await tester.tap(find.text('清空统计'));
      await tester.pumpAndSettle();

      // 账本真的空了，并且那一行退回置灰的「暂无」。
      expect(await ListeningStatsStore().load(), isEmpty);
      expect(find.text('暂无听歌统计记录'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('暂停记录听歌历史的镜像开关写回同一个 state', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('数据与隐私'));
      await tester.pumpAndSettle();

      expect(state.pauseListeningHistory, isFalse);
      await tester.tap(find.text('暂停记录听歌历史'));
      await tester.pumpAndSettle();
      expect(state.pauseListeningHistory, isTrue);
    });

    testWidgets('恢复默认设置要确认，且只复位开关——收藏与账号都在', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      state.favs.add('fav-1');
      state.markLyricOffset(900);
      state.markShowLyricRomaji(true);
      state.markSkipIntro(true);
      state.markWifiOnlyPreload(true);
      state.markPreloadAhead(5);
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('数据与隐私'));
      await tester.pumpAndSettle();

      final resetRow = find.byKey(
        const ValueKey<String>('data-reset-defaults'),
      );
      expect(resetRow, findsOneWidget);
      expect(
        find.descendant(of: resetRow, matching: find.text('恢复默认设置')),
        findsOneWidget,
      );

      // 先弹确认表，没确认之前什么都不动。
      await tester.tap(find.descendant(of: resetRow, matching: find.text('恢复')));
      await tester.pumpAndSettle();
      expect(find.text('恢复默认设置？'), findsOneWidget);
      expect(state.skipIntro, isTrue);

      await tester.tap(find.text('恢复默认'));
      await tester.pumpAndSettle();

      expect(state.skipIntro, isFalse);
      expect(state.wifiOnlyPreload, isFalse);
      expect(state.preloadAhead, 2);
      expect(state.lyricOffsetMs, 0);
      expect(state.showLyricRomaji, isFalse);
      // 内容数据一律保留。
      expect(state.favs, contains('fav-1'));

      await tester.pump(const Duration(seconds: 3));
    });
  });

  // ── ⑦ 设置 → 关于与更新（曲库口径） ─────────────────────────────────────
  group('设置 · 关于与更新', () {
    testWidgets('信息板块不再重复曲库或诊断文本', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('关于与更新'));
      await tester.pumpAndSettle();

      expect(find.text('书库'), findsNothing);
      expect(find.text('版本'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
    });
  });
}
