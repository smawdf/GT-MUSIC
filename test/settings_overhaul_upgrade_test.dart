import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/audio_eq.dart';
import 'package:gt_listen/core/liquid_glass.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/listening_stats.dart';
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
    kNavBarMaterial = NavBarMaterial.liquid;
    kGlassHiTrans = true;
    AudioCache.maxBudgetBytes = AudioCache.budgetBytes;
  });

  tearDown(() {
    kNavBarMaterial = NavBarMaterial.liquid;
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
  group('均衡器', () {
    testWidgets('目录页「应用」段直接有均衡器入口，点开就是 EqPage 与实时曲线', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      await tester.pumpWidget(settingsHost(state: state));
      await tester.pumpAndSettle();

      final entry = find.byKey(
        const ValueKey<String>('settings-root-eq-entry'),
      );
      expect(entry, findsOneWidget);
      expect(find.text('均衡器与音效'), findsOneWidget);
      // 行尾直接报当前预设，不点进去也知道 EQ 现在是关着的。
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
      expect(
        find.byKey(const ValueKey<String>('eq-curve-card')),
        findsOneWidget,
      );
      // 5 根竖向数轴推子一根不少（audio_eq_soundcheck_test 也锁着这个数）。
      expect(find.byType(EqBandFader), findsNWidgets(kEqBandCount));
      expect(find.text('5 段频响调节'), findsOneWidget);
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
    testWidgets('三张风格方案卡 + 交互式底栏预览 + 材质分段 + 两个底栏开关', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final skin = SkinController();
      addTearDown(skin.dispose);

      await tester.pumpWidget(
        MaterialApp(home: AppearancePage(state: state, skin: skin)),
      );
      await tester.pumpAndSettle();

      for (final id in <String>['apple', 'frosted', 'liquid']) {
        expect(
          find.byKey(ValueKey<String>('appearance-scene-$id')),
          findsOneWidget,
          reason: '缺了风格方案卡 $id',
        );
      }
      expect(
        find.byKey(const ValueKey<String>('appearance-bar-preview')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('appearance-bar-material')),
        findsOneWidget,
      );
      // 三段材质的第一档与 NavBarMaterial.liquid.label 逐字一致 ——
      // 三处说的都是同一个枚举，不该出现「玻璃 / 液态玻璃」两套说法。
      expect(NavBarMaterial.liquid.label, '液态玻璃');
      final materialSeg = find.byKey(
        const ValueKey<String>('appearance-bar-material'),
      );
      expect(
        find.descendant(
          of: materialSeg,
          matching: find.text(NavBarMaterial.liquid.label),
        ),
        findsOneWidget,
      );
      // 「液态玻璃」现在同页出现两次（材质分段 + 总开关），总开关按 Key 定位。
      expect(
        find.byKey(const ValueKey<String>('appearance-liquid-glass-row')),
        findsOneWidget,
      );
      // 自然层级：风格方案与底栏材质排在「液体切换与音效」之上。
      final materialY = tester.getTopLeft(materialSeg).dy;
      final sceneY = tester.getTopLeft(find.text('风格方案')).dy;
      final liquidY = tester.getTopLeft(find.text('液体切换与音效')).dy;
      expect(sceneY, lessThan(liquidY), reason: '风格方案该在液体切换之前');
      expect(materialY, lessThan(liquidY), reason: '底部导航栏该在液体切换之前');
      expect(
        find.byKey(const ValueKey<String>('appearance-dock-auto-collapse')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('appearance-dock-labels')),
        findsOneWidget,
      );
      // 封面环境光搬进外观页。
      expect(find.text('封面环境光'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('appearance-ambient-breath')),
        findsOneWidget,
      );

      // ① 极速磨砂省电：磨砂材质 + 关动态封面 + 动态背景静止。
      await tester.tap(find.text('极速磨砂省电'));
      await tester.pumpAndSettle();
      expect(skin.navBarMaterial, NavBarMaterial.frosted);
      expect(kNavBarMaterial, NavBarMaterial.frosted);
      expect(skin.animatedArt, isFalse);
      expect(state.meshStatic, isTrue);

      // ② 液态玻璃沉浸：材质回液态 + 总开关点亮 + 折射 + 动态封面。
      state.markHiTransGlass(false);
      kGlassHiTrans = false;
      await tester.pumpAndSettle();
      await tester.tap(find.text('液态玻璃沉浸'));
      await tester.pumpAndSettle();
      expect(skin.navBarMaterial, NavBarMaterial.liquid);
      expect(state.hiTransGlass, isTrue);
      expect(kGlassHiTrans, isTrue);
      expect(skin.glass, isTrue);
      expect(skin.animatedArt, isTrue);

      // ③ 材质分段：点「纯色」立刻落到 solid，并同步全局读口。
      final seg = find.byKey(
        const ValueKey<String>('appearance-bar-material'),
      );
      await tester.tap(find.descendant(of: seg, matching: find.text('纯色')));
      await tester.pumpAndSettle();
      expect(skin.navBarMaterial, NavBarMaterial.solid);
      expect(kNavBarMaterial, NavBarMaterial.solid);
      // 行副标跟着换，说明「省电」这件事被解释出来了。
      expect(find.text('零模糊纯色卡片，最低渲染开销，老机型首选'), findsOneWidget);

      // ④ 两个底栏开关。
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

      // ⑤ 封面环境光开关写回 AppState。
      expect(state.ambientBreath, isTrue);
      await tester.tap(find.text('封面环境光'));
      await tester.pumpAndSettle();
      expect(state.ambientBreath, isFalse);

      await tester.pump(const Duration(seconds: 3));
    });
  });

  // ── ③ 设置 → 外观与界面（去掉重名子行 + 内联材质三段） ──────────────────
  group('设置 · 外观与界面', () {
    testWidgets('不再出现重名的「外观与界面」子行，主题模式还在，材质可两跳切换', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final skin = SkinController();
      addTearDown(skin.dispose);
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(
        settingsHost(state: state, key: key, skin: skin),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('外观与界面'));
      await tester.pumpAndSettle();

      // 这一层本身就是「外观与界面」：里面不该再有一个同名子行。
      // 顶栏标题当然还叫这个名字，所以判据取「行标题」而不是「屏幕上有这串字」。
      expect(
        find.byWidgetPredicate((w) => w is IosListRow && w.title == '外观与界面'),
        findsNothing,
      );
      expect(find.text('高级外观与主题定制'), findsOneWidget);
      // settings_shell_test 的既有契约：点进这一层就能看到主题模式。
      expect(find.text('界面主题模式'), findsOneWidget);

      final seg = find.byKey(
        const ValueKey<String>('settings-appearance-bar-material'),
      );
      expect(seg, findsOneWidget);
      expect(find.text('液态玻璃'), findsOneWidget);

      await tester.tap(find.descendant(of: seg, matching: find.text('轻磨砂')));
      await tester.pumpAndSettle();

      expect(skin.navBarMaterial, NavBarMaterial.frosted);
      expect(kNavBarMaterial, NavBarMaterial.frosted);
      expect(find.text('封面环境光'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
    });
  });

  // ── ④ 设置 → 播放与歌词（分组标题 + 三个新歌词项 + Wi-Fi 预加载） ────────
  group('设置 · 播放与歌词', () {
    testWidgets('五段小标题分组，歌词翻译/罗马音/偏移重置与仅在 Wi-Fi 预加载都在', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      state.markLyricOffset(1200);
      state.markLyricOffsetForRid('wy:1', 400);
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('播放与歌词'));
      await tester.pumpAndSettle();

      for (final header in <String>[
        '音效与均衡',
        '播放行为',
        '歌词显示',
        '音质与移动网络',
        '定时与隐私',
      ]) {
        expect(find.text(header), findsOneWidget, reason: '缺了分组标题「$header」');
      }

      expect(
        find.byKey(const ValueKey<String>('settings-lyric-trans')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-lyric-romaji')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-lyric-offset-reset')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-wifi-only-preload')),
        findsOneWidget,
      );
      // 既有键一个不少：省流、私密听歌、音效开关。
      for (final k in <String>[
        'settings-sound-check-switch',
        'settings-eq-entry',
        'settings-cellular-saver',
        'settings-cellular-quality',
        'settings-pause-history',
      ]) {
        expect(find.byKey(ValueKey<String>(k)), findsOneWidget, reason: '缺了 $k');
      }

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

      // Wi-Fi 预加载默认关 → 点一下开。
      expect(state.wifiOnlyPreload, isFalse);
      await tester.tap(find.text('仅在 Wi-Fi 下预加载'));
      await tester.pumpAndSettle();
      expect(state.wifiOnlyPreload, isTrue);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('播放行为里「单曲」取代了听书味的「单回」', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final key = GlobalKey<SettingsViewState>();
      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('播放与歌词'));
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

  // ── ⑥ 设置 → 数据与存储（文件备份 / 隐私镜像 / 恢复默认） ────────────────
  group('设置 · 数据与存储', () {
    testWidgets('文件导出与文件导入入口都在，备份卡仍报剪贴板两条', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('数据与存储'));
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

      await tester.tap(find.text('数据与存储'));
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
        find.text('共 1 条听歌记录，清空后音乐回忆将重新累计。'),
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
      expect(find.text('暂无听歌统计记录。'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('暂停记录听歌历史的镜像开关写回同一个 state', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('数据与存储'));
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

      await tester.tap(find.text('数据与存储'));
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

  // ── ⑦ 设置 → 服务与支持（曲库口径） ─────────────────────────────────────
  group('设置 · 服务与支持', () {
    testWidgets('信息板块报「曲库」，不再出现听书味的「书库」', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final key = GlobalKey<SettingsViewState>();

      await tester.pumpWidget(settingsHost(state: state, key: key));
      await tester.pumpAndSettle();

      await tester.tap(find.text('服务与支持'));
      await tester.pumpAndSettle();

      expect(find.text('曲库'), findsOneWidget);
      expect(find.text('书库'), findsNothing);
      expect(find.text('版本'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
    });
  });
}
