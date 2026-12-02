import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/audio_eq.dart';
import 'package:gt_listen/core/liquid_glass.dart';
import 'package:gt_listen/core/nav_glass_shell.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/cover_cache.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/meilo_dock.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 底栏材质三档（液态玻璃 / 轻磨砂 / 纯色省电）、底栏两个开关、缓存预算与
/// 三块缓存（音频 / 封面 / 歌词）的占用统计与清空、Wi-Fi 预加载、EQ 主开关
/// 记忆、歌词校正总复位。
///
/// 这些键一旦松掉，症状都是「设置了没反应」或者「点清空没清掉」，很难从
/// UI 上看出来，所以逐条钉住。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const backup = SettingsBackup();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // 全局材质量是材质层的每帧读口，用例之间必须复位，否则会串味。
    kNavBarMaterial = NavBarMaterial.liquid;
    kGlassHiTrans = true;
    AudioCache.maxBudgetBytes = AudioCache.budgetBytes;
  });

  tearDown(() {
    kNavBarMaterial = NavBarMaterial.liquid;
    kGlassHiTrans = true;
    AudioCache.maxBudgetBytes = AudioCache.budgetBytes;
    CoverCache.useDirectory(null);
    LyricDiskCache.useDirectory(null);
  });

  // ── ① 皮肤三件套：材质档 / 底栏自动收起 / 底栏文字 ──────────────────────
  group('SkinController 底栏材质与两个开关', () {
    test('默认值保持既有行为：液态玻璃 + 自动收起 + 显示文字', () {
      final skin = SkinController();
      expect(skin.navBarMaterial, NavBarMaterial.liquid);
      expect(skin.dockAutoCollapse, isTrue);
      expect(skin.showDockLabels, isTrue);
      // 全局读口与实例同值（构造完就同步过一次）。
      expect(kNavBarMaterial, NavBarMaterial.liquid);
    });

    test('三档材质都能落盘并读回，且同步写进全局读口', () async {
      for (final material in NavBarMaterial.values) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final skin = SkinController();
        await skin.setNavBarMaterial(material);
        // 同步：不等下一个 await，材质层立刻就能读到新档。
        expect(kNavBarMaterial, material);
        expect(
          (await SharedPreferences.getInstance()).getString(
            SkinController.keyNavBarMaterial,
          ),
          material.id,
        );

        final again = await SkinController.load();
        expect(again.navBarMaterial, material);
        expect(kNavBarMaterial, material);
      }
    });

    test('两个底栏开关落盘并读回', () async {
      final skin = SkinController();
      await skin.setDockAutoCollapse(false);
      await skin.setShowDockLabels(false);
      expect(skin.dockAutoCollapse, isFalse);
      expect(skin.showDockLabels, isFalse);

      final again = await SkinController.load();
      expect(again.dockAutoCollapse, isFalse);
      expect(again.showDockLabels, isFalse);
    });

    test('盘上是非法材质 id 时回落液态玻璃', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'skin.nav_bar_material': 'metal',
        'skin.dock_auto_collapse': true,
        'skin.dock_labels': true,
      });
      final skin = await SkinController.load();
      expect(skin.navBarMaterial, NavBarMaterial.liquid);
      expect(NavBarMaterial.fromId('metal'), NavBarMaterial.liquid);
      expect(NavBarMaterial.fromId(null), NavBarMaterial.liquid);
    });

    test('reset() 把三项一起回默认并清盘', () async {
      final skin = SkinController();
      await skin.setNavBarMaterial(NavBarMaterial.solid);
      await skin.setDockAutoCollapse(false);
      await skin.setShowDockLabels(false);

      await skin.reset();
      expect(skin.navBarMaterial, NavBarMaterial.liquid);
      expect(skin.dockAutoCollapse, isTrue);
      expect(skin.showDockLabels, isTrue);
      // 全局读口也要跟着回默认，否则底栏会停在上一档（纯色）画。
      expect(kNavBarMaterial, NavBarMaterial.liquid);

      final sp = await SharedPreferences.getInstance();
      expect(sp.getString(SkinController.keyNavBarMaterial), isNull);
      expect(sp.getBool(SkinController.keyDockAutoCollapse), isNull);
      expect(sp.getBool(SkinController.keyShowDockLabels), isNull);
    });

    test('reload() 从盘上重读三项（恢复备份之后走这条）', () async {
      final skin = SkinController();
      final sp = await SharedPreferences.getInstance();
      await sp.setString(
        SkinController.keyNavBarMaterial,
        NavBarMaterial.frosted.id,
      );
      await sp.setBool(SkinController.keyDockAutoCollapse, false);
      await sp.setBool(SkinController.keyShowDockLabels, false);

      await skin.reload();
      expect(skin.navBarMaterial, NavBarMaterial.frosted);
      expect(skin.dockAutoCollapse, isFalse);
      expect(skin.showDockLabels, isFalse);
      expect(kNavBarMaterial, NavBarMaterial.frosted);
    });
  });

  // ── ② 备份：五个新键的导出 / 恢复 / 拒收 ────────────────────────────────
  group('SettingsBackup 新键', () {
    test('五个键都在白名单里并原样往返', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'skin.nav_bar_material': 'solid',
        'skin.dock_auto_collapse': false,
        'skin.dock_labels': false,
        'set.cacheBudgetMb': 2048,
        'set.wifiOnlyPreload': true,
      });
      final body = await backup.exportJson();
      final exported =
          Map<String, Object?>.from(jsonDecode(body) as Map)['prefs']! as Map;
      expect(exported['skin.nav_bar_material'], 'solid');
      expect(exported['skin.dock_auto_collapse'], isFalse);
      expect(exported['skin.dock_labels'], isFalse);
      expect(exported['set.cacheBudgetMb'], 2048);
      expect(exported['set.wifiOnlyPreload'], isTrue);

      // 换一台「干净」的设备恢复。
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final restored = await backup.applyJson(body);
      expect(restored.ok, isTrue);
      expect(restored.applied, 5);
      expect(restored.skipped, 0);

      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('skin.nav_bar_material'), 'solid');
      expect(sp.getBool('skin.dock_auto_collapse'), isFalse);
      expect(sp.getBool('skin.dock_labels'), isFalse);
      expect(sp.getInt('set.cacheBudgetMb'), 2048);
      expect(sp.getBool('set.wifiOnlyPreload'), isTrue);
    });

    test('非法值整键拒收：不覆盖本机当前设置', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'skin.nav_bar_material': 'frosted',
        'set.cacheBudgetMb': 512,
      });
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{
            // 认不出的材质 id / 不在五档里的预算 / 类型不对的三个开关。
            'skin.nav_bar_material': 'metal',
            'set.cacheBudgetMb': 300,
            'skin.dock_auto_collapse': 'yes',
            'skin.dock_labels': 1,
            'set.wifiOnlyPreload': 'true',
          },
        }),
      );

      expect(result.applied, 0);
      expect(result.skipped, 5);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('skin.nav_bar_material'), 'frosted');
      expect(sp.getInt('set.cacheBudgetMb'), 512);
      expect(sp.getBool('skin.dock_auto_collapse'), isNull);
      expect(sp.getBool('skin.dock_labels'), isNull);
      expect(sp.getBool('set.wifiOnlyPreload'), isNull);
    });

    test('0 也是合法的缓存预算（不限 / 手动管理）', () async {
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{'set.cacheBudgetMb': 0},
        }),
      );
      expect(result.applied, 1);
      expect(
        (await SharedPreferences.getInstance()).getInt('set.cacheBudgetMb'),
        0,
      );
    });
  });

  // ── ③ 三条材质路径 ──────────────────────────────────────────────────────
  group('navGlassShell 材质分岔', () {
    Widget shell(NavBarMaterial material) {
      kNavBarMaterial = material;
      return MaterialApp(
        home: Scaffold(
          body: Center(
            child: navGlassShell(
              dark: false,
              settings: kNavGlassLight,
              radius: BorderRadius.circular(28),
              width: 320,
              height: 56,
              child: const Center(child: Text('玻璃')),
            ),
          ),
        ),
      );
    }

    testWidgets('frosted：轻磨砂面（有模糊、没有库玻璃组件）', (tester) async {
      await tester.pumpWidget(shell(NavBarMaterial.frosted));
      await tester.pump();

      expect(find.byType(FrostedNavSurface), findsOneWidget);
      expect(find.byType(SolidNavSurface), findsNothing);
      expect(find.byType(BackdropFilter), findsOneWidget);
      // 关键：这一档根本不进折射管线。
      expect(find.byType(GlassContainer), findsNothing);
      // 子树照常挂载（底栏四格、迷你条内容都在里面）。
      expect(find.text('玻璃'), findsOneWidget);

      final blur = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
      expect(blur.filter, isNotNull);
      expect(FrostedNavSurface.blurSigma, 22);
    });

    testWidgets('solid：纯色面（零模糊、零离屏层）', (tester) async {
      await tester.pumpWidget(shell(NavBarMaterial.solid));
      await tester.pump();

      expect(find.byType(SolidNavSurface), findsOneWidget);
      expect(find.byType(FrostedNavSurface), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(GlassContainer), findsNothing);
      expect(find.text('玻璃'), findsOneWidget);
    });

    testWidgets('liquid：仍是库的玻璃组件（默认档零变化）', (tester) async {
      await tester.pumpWidget(shell(NavBarMaterial.liquid));
      await tester.pump();

      expect(find.byType(FrostedNavSurface), findsNothing);
      expect(find.byType(SolidNavSurface), findsNothing);
      expect(find.byType(GlassContainer), findsWidgets);
      expect(find.text('玻璃'), findsOneWidget);
    });

    testWidgets('液态玻璃总开关关掉时退成纯色面（一条离屏层都不留）', (tester) async {
      kGlassHiTrans = false;
      await tester.pumpWidget(shell(NavBarMaterial.liquid));
      await tester.pump();

      // 「不要玻璃」= 零模糊、零折射：这一档连库组件都不挂。
      expect(find.byType(SolidNavSurface), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(GlassContainer), findsNothing);
      expect(find.byType(FrostedNavSurface), findsNothing);
    });

    testWidgets('选了轻磨砂就不受液态玻璃总开关影响', (tester) async {
      kGlassHiTrans = false;
      await tester.pumpWidget(shell(NavBarMaterial.frosted));
      await tester.pump();

      // 轻磨砂本来就不吃折射管线：关掉总开关不该把它降级成纯色。
      expect(find.byType(FrostedNavSurface), findsOneWidget);
      expect(find.byType(SolidNavSurface), findsNothing);
      expect(find.byType(GlassContainer), findsNothing);
    });
  });

  // ── ④ MeiloDock 的轻量档 ────────────────────────────────────────────────
  group('MeiloDock 轻量材质', () {
    const tabs = <MeiloDockTab>[
      MeiloDockTab(icon: Icons.home_outlined, label: '首页'),
      MeiloDockTab(icon: Icons.explore, label: '发现'),
      MeiloDockTab(icon: Icons.library_music, label: '书库'),
      MeiloDockTab(icon: Icons.settings_outlined, label: '设置'),
    ];

    Future<void> pumpDock(
      WidgetTester tester, {
      NavBarMaterial material = NavBarMaterial.frosted,
      bool showLabels = true,
      ValueChanged<int>? onSelected,
      VoidCallback? onSearch,
    }) async {
      kNavBarMaterial = material;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 80,
                child: MeiloDock(
                  index: 0,
                  dark: false,
                  tabs: tabs,
                  material: material,
                  showLabels: showLabels,
                  morph: const AlwaysStoppedAnimation<double>(0),
                  onSelected: onSelected ?? (_) {},
                  onSearch: onSearch ?? () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('frosted：不挂库的四格条，四格与搜索圆都在', (tester) async {
      await pumpDock(tester);

      // 折射组件一个都不该挂（那是这一档要省掉的全部开销）。
      expect(find.byType(GlassTabBar), findsNothing);
      expect(find.byType(FrostedNavSurface), findsWidgets);
      for (final tab in tabs) {
        expect(find.text(tab.label), findsOneWidget);
      }
      expect(find.byKey(const Key('dock-lightweight-search')), findsOneWidget);
    });

    testWidgets('solid：底栏整条零 BackdropFilter', (tester) async {
      await pumpDock(tester, material: NavBarMaterial.solid);
      expect(find.byType(SolidNavSurface), findsWidgets);
      expect(find.byType(GlassTabBar), findsNothing);
      // 两颗紧凑圆与四格条都走同一条纯色快路径：整条底栏没有一处模糊。
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('frosted：点第三格提交 2', (tester) async {
      final picked = <int>[];
      await pumpDock(tester, onSelected: picked.add);
      await tester.tap(find.text('书库'));
      await tester.pump();
      expect(picked, <int>[2]);
    });

    testWidgets('showLabels: false 时四格只剩图标', (tester) async {
      await pumpDock(tester, showLabels: false);
      for (final tab in tabs) {
        expect(find.text(tab.label), findsNothing);
      }
      // 图标仍在（找的是 MeiloDockTab 里的字形）。
      expect(find.byIcon(Icons.home_outlined), findsWidgets);
    });

    testWidgets('liquid：仍由库的 GlassTabBar 承载', (tester) async {
      await pumpDock(tester, material: NavBarMaterial.liquid);
      expect(find.byType(GlassTabBar), findsOneWidget);
      expect(find.byType(SolidNavSurface), findsNothing);
    });
  });

  // ── ⑤ 缓存预算与三块缓存 ────────────────────────────────────────────────
  group('AudioCache 预算', () {
    setUp(() {
      AudioCache.useDirectory(
        Directory('${Directory.systemTemp.path}/gt_audio_t_material'),
      );
      AudioCache.maxBudgetBytes = AudioCache.budgetBytes;
    });

    tearDown(() async {
      await AudioCache.clear();
      AudioCache.useDirectory(null);
    });

    Future<File> cached(
      String bookId,
      String rid, {
      int bytes = 4000,
      Duration age = Duration.zero,
    }) async {
      final file = await AudioCache.fileFor(bookId, rid);
      await file.writeAsBytes(List<int>.filled(bytes, 7));
      await AudioCache.markDone(file);
      if (age > Duration.zero) {
        await file.setLastModified(DateTime.now().subtract(age));
      }
      return file;
    }

    test('maxBudgetBytes 就是 trim() 的默认预算', () async {
      final old = await cached('t_budget', 'old', age: const Duration(days: 2));
      final fresh = await cached('t_budget', 'fresh');
      // 两个 4KB 的文件塞进 6KB 的预算：最旧的那份必须被淘汰。
      AudioCache.maxBudgetBytes = 6000;
      await AudioCache.trim();

      expect(await old.exists(), isFalse);
      expect(await fresh.exists(), isTrue);
    });

    test('maxBudgetBytes == 0 表示不限：一个字节都不淘汰', () async {
      final a = await cached('t_unlimited', 'a', age: const Duration(days: 3));
      final b = await cached('t_unlimited', 'b', age: const Duration(days: 2));
      final c = await cached('t_unlimited', 'c');
      AudioCache.maxBudgetBytes = 0;
      await AudioCache.trim();

      expect(await a.exists(), isTrue);
      expect(await b.exists(), isTrue);
      expect(await c.exists(), isTrue);
      // 显式传 0 也是同一口径。
      await AudioCache.trim(budget: 0);
      expect(await a.exists(), isTrue);
    });

    test('AppState 选档位时把 MB 换算成字节，0 表示不限', () {
      final state = AppState();
      state.markAudioCacheBudgetMb(256);
      expect(state.audioCacheBudgetMb, 256);
      expect(AudioCache.maxBudgetBytes, 256 << 20);

      state.markAudioCacheBudgetMb(2048);
      expect(AudioCache.maxBudgetBytes, 2048 << 20);

      state.markAudioCacheBudgetMb(0);
      expect(state.audioCacheBudgetMb, 0);
      expect(AudioCache.maxBudgetBytes, 0);
    });
  });

  group('CoverCache 占用与清空', () {
    late Directory dir;

    setUp(() async {
      dir = Directory('${Directory.systemTemp.path}/gt_covers_t_material');
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      CoverCache.useDirectory(dir);
    });

    test('只数 .img：张数与字节对得上，clear 之后归零', () async {
      await File('${dir.path}/a.img').writeAsBytes(List<int>.filled(1200, 1));
      await File('${dir.path}/b.img').writeAsBytes(List<int>.filled(800, 2));
      // 没下完的半截不算占用。
      await File('${dir.path}/c.img.part')
          .writeAsBytes(List<int>.filled(400, 3));

      final usage = await CoverCache.usage();
      expect(usage.count, 2);
      expect(usage.bytes, 2000);
      expect(usage.isEmpty, isFalse);

      await CoverCache.clear();
      final after = await CoverCache.usage();
      expect(after.count, 0);
      expect(after.bytes, 0);
      expect(after.isEmpty, isTrue);
      // 目录里的文件全被清掉（半截也在内）。
      expect(await dir.list().toList(), isEmpty);
    });

    test('目录不存在时 usage 返回空、clear 不抛', () async {
      final missing = Directory(
        '${Directory.systemTemp.path}/gt_covers_t_missing',
      );
      if (await missing.exists()) await missing.delete(recursive: true);
      CoverCache.useDirectory(missing);
      expect((await CoverCache.usage()).isEmpty, isTrue);
      // 连点两次也不该抛：清空是幂等的。
      await CoverCache.clear();
      await CoverCache.clear();
      expect((await CoverCache.usage()).isEmpty, isTrue);
    });
  });

  group('LyricDiskCache 占用与清空', () {
    setUp(() {
      LyricDiskCache.useDirectory(
        Directory('${Directory.systemTemp.path}/gt_lyrics_t_material'),
      );
      LyricDiskCache.clearSync();
    });

    tearDown(() => LyricDiskCache.clearSync());

    LyricsFound found(String text) => LyricsFound(
      Lrc.fromLines(<LyricLine>[
        LyricLine(at: const Duration(seconds: 1), text: text),
        const LyricLine(at: Duration(seconds: 5), text: '第二句'),
      ]),
      'test',
    );

    test('只数 .json：clear 之后盘上与内存都干净', () async {
      await LyricDiskCache.write('歌一|歌手|200|', found('第一句'));
      await LyricDiskCache.write('歌二|歌手|210|', found('另一句'));

      final usage = await LyricDiskCache.usage();
      expect(usage.count, 2);
      expect(usage.bytes, greaterThan(0));

      await LyricDiskCache.clear();
      expect((await LyricDiskCache.usage()).count, 0);
      expect((await LyricDiskCache.usage()).bytes, 0);
      expect(await LyricDiskCache.read('歌一|歌手|200|'), isNull);
    });

    test('目录不存在时 usage 返回空、clear 不抛', () async {
      LyricDiskCache.clearSync();
      await LyricDiskCache.clear();
      expect((await LyricDiskCache.usage()).isEmpty, isTrue);
      await LyricDiskCache.clear();
    });
  });

  // ── ⑥ AppState：EQ 主开关记忆 / 歌词校正复位 / 新设置持久化 ──────────────
  group('AppState 新设置', () {
    test('EQ 主开关：关掉记住当前预设，打开时原样恢复', () {
      final state = AppState();
      state.markEqPreset('jazz');
      expect(state.eqEnabled, isTrue);
      expect(state.eqLastPreset, EqPreset.jazz.id);

      state.setEqEnabled(false);
      expect(state.eqEnabled, isFalse);
      expect(state.eqPreset, EqPreset.off.id);
      expect(state.eqBands, EqPreset.off.bandsDb);
      // 关掉不影响记忆。
      expect(state.eqLastPreset, EqPreset.jazz.id);

      state.setEqEnabled(true);
      expect(state.eqEnabled, isTrue);
      expect(state.eqPreset, EqPreset.jazz.id);
      expect(state.eqBands, EqPreset.jazz.bandsDb);
    });

    test('eqLastPreset 是 off 时打开主开关退回低音增强', () {
      final state = AppState();
      state.eqLastPreset = EqPreset.off.id;
      state.setEqEnabled(true);
      expect(state.eqPreset, EqPreset.bassBoost.id);
    });

    test('关掉主开关后冷启动仍记得那支预设', () async {
      final state = AppState();
      state.markEqPreset('vocalBoost');
      state.setEqEnabled(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final again = AppState();
      await again.loadSettings();
      expect(again.eqPreset, EqPreset.off.id);
      expect(again.eqLastPreset, EqPreset.vocalBoost.id);
      again.setEqEnabled(true);
      expect(again.eqPreset, EqPreset.vocalBoost.id);
    });

    test('resetAllLyricOffsets 清掉全局与逐曲校正并写盘', () async {
      final state = AppState();
      state.markLyricOffset(1200);
      state.markLyricOffsetForRid('r1', 400);
      state.markLyricOffsetForRid('r2', -300);
      expect(state.lyricOffsetMs, 1200);
      expect(state.effectiveLyricOffsetMs('r1'), 1600);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      state.resetAllLyricOffsets();
      expect(state.lyricOffsetMs, 0);
      expect(state.lyricOffsetForRid('r1'), 0);
      expect(state.lyricOffsetForRid('r2'), 0);
      expect(state.effectiveLyricOffsetMs('r1'), 0);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final again = AppState();
      await again.loadSettings();
      expect(again.lyricOffsetMs, 0);
      expect(again.lyricOffsetForRid('r1'), 0);
      expect(
        (await SharedPreferences.getInstance()).getString(
          'pref.lyricOffsetByRid',
        ),
        '{}',
      );
    });

    test('缓存上限与 Wi-Fi 预加载写盘并能重新读回', () async {
      final state = AppState();
      state.markAudioCacheBudgetMb(1024);
      state.markWifiOnlyPreload(true);
      expect(state.audioCacheBudgetMb, 1024);
      expect(state.wifiOnlyPreload, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final again = AppState();
      await again.loadSettings();
      expect(again.audioCacheBudgetMb, 1024);
      expect(again.wifiOnlyPreload, isTrue);
      // 读回设置时缓存层的预算也要跟着对齐（它是进程级静态量）。
      expect(AudioCache.maxBudgetBytes, 1024 << 20);
    });

    test('缓存上限只认五档，其余落回 512', () async {
      final state = AppState();
      state.markAudioCacheBudgetMb(300);
      expect(state.audioCacheBudgetMb, 512);
      expect(AudioCache.maxBudgetBytes, 512 << 20);

      SharedPreferences.setMockInitialValues(<String, Object>{
        'set.cacheBudgetMb': 777,
      });
      final dirty = AppState();
      await dirty.loadSettings();
      expect(dirty.audioCacheBudgetMb, 512);
    });

    test('resetAppDefaults 复位播放/歌词/网络，但不动收藏与历史', () async {
      final state = AppState();
      state.markLyricOffset(900);
      state.markLyricOffsetForRid('r1', 300);
      state.markEqPreset('jazz');
      state.markEqPreset('off');
      state.markWifiOnlyPreload(true);
      state.markAudioCacheBudgetMb(2048);
      state.markSkipIntro(true);
      state.markPreloadAhead(5);
      state.markCrossFadeSeconds(6);
      state.markGaplessPlayback(false);
      state.markShowLyricRomaji(true);
      state.favs.add('fav1');

      await state.resetAppDefaults();

      expect(state.speed, 1.0);
      expect(state.autoResume, isTrue);
      expect(state.crossFade, isTrue);
      expect(state.crossFadeSeconds, 0);
      expect(state.gaplessPlayback, isTrue);
      expect(state.allowAudioMixing, isFalse);
      expect(state.soundCheck, isFalse);
      expect(state.eqPreset, EqPreset.off.id);
      expect(state.eqLastPreset, EqPreset.bassBoost.id);
      expect(state.skipIntro, isFalse);
      expect(state.skipOutro, isFalse);
      expect(state.cellularDataSaver, isFalse);
      expect(state.wifiOnlyPreload, isFalse);
      expect(state.pauseListeningHistory, isFalse);
      expect(state.audioCacheBudgetMb, 512);
      expect(AudioCache.maxBudgetBytes, 512 << 20);
      expect(state.preloadAhead, 2);
      expect(state.lyricScale, 1.0);
      expect(state.lyricGlowSpeed, 1.0);
      expect(state.lyricOffsetMs, 0);
      expect(state.lyricOffsetForRid('r1'), 0);
      expect(state.showLyricTranslation, isTrue);
      expect(state.showLyricRomaji, isFalse);

      // 内容数据原样保留。
      expect(state.favs, contains('fav1'));
    });
  });
}
