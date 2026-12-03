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
    // 全局材质读口是材质层的每帧读口，用例之间必须复位，否则会串味。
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
    CoverCache.useDirectory(null);
    LyricDiskCache.useDirectory(null);
  });

  // ── ① 皮肤：液态玻璃两个参数 + 底栏两个开关 ────────────────────────────
  group('SkinController 液态玻璃参数与两个开关', () {
    test('默认值：0.60 / 0.40 + 自动收起 + 显示文字', () {
      expect(kDefaultGlassRefraction, 0.60);
      expect(kDefaultGlassTransparency, 0.40);
      final skin = SkinController();
      expect(skin.glassRefraction, kDefaultGlassRefraction);
      expect(skin.glassTransparency, kDefaultGlassTransparency);
      expect(skin.dockAutoCollapse, isTrue);
      expect(skin.showDockLabels, isTrue);
    });

    test('两个参数都能落盘并读回，且同步写进全局读口', () async {
      final skin = SkinController();
      await skin.setGlassRefraction(0.83);
      await skin.setGlassTransparency(0.12);
      // 同步：不等下一个 await，材质层立刻就能读到新值。
      expect(kGlassRefraction, 0.83);
      expect(kGlassTransparency, 0.12);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getDouble(SkinController.keyGlassRefraction), 0.83);
      expect(sp.getDouble(SkinController.keyGlassTransparency), 0.12);

      final again = await SkinController.load();
      expect(again.glassRefraction, 0.83);
      expect(again.glassTransparency, 0.12);
      expect(kGlassRefraction, 0.83);
      expect(kGlassTransparency, 0.12);
    });

    test('越界值一律夹到 0..1', () async {
      final skin = SkinController();
      await skin.setGlassRefraction(2.5);
      await skin.setGlassTransparency(-1.0);
      expect(skin.glassRefraction, 1.0);
      expect(skin.glassTransparency, 0.0);
      expect(kGlassRefraction, 1.0);
      expect(kGlassTransparency, 0.0);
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

    test('老用户迁移：旧三档材质键映射到折射 / 透明度', () async {
      // frosted → 无折射、略厚的 0.35。
      SharedPreferences.setMockInitialValues(<String, Object>{
        'skin.nav_bar_material': 'frosted',
      });
      var skin = await SkinController.load();
      expect(skin.glassRefraction, 0.0);
      expect(skin.glassTransparency, 0.35);

      // solid → 无折射、几乎不透明的 0.05。
      SharedPreferences.setMockInitialValues(<String, Object>{
        'skin.nav_bar_material': 'solid',
      });
      skin = await SkinController.load();
      expect(skin.glassRefraction, 0.0);
      expect(skin.glassTransparency, 0.05);

      // liquid + 以前关过「折射与色散」→ 不折射，但保留默认通透度。
      SharedPreferences.setMockInitialValues(<String, Object>{
        'skin.nav_bar_material': 'liquid',
        'skin.glass': false,
      });
      skin = await SkinController.load();
      expect(skin.glassRefraction, 0.0);
      expect(skin.glassTransparency, 0.40);

      // 认不出的旧 id（以及全新安装）→ 默认平衡档。
      SharedPreferences.setMockInitialValues(<String, Object>{
        'skin.nav_bar_material': 'metal',
      });
      skin = await SkinController.load();
      expect(skin.glassRefraction, kDefaultGlassRefraction);
      expect(skin.glassTransparency, kDefaultGlassTransparency);
    });

    test('新键存在时不再看旧键', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'skin.nav_bar_material': 'solid',
        'skin.glass_refraction': 0.7,
        'skin.glass_transparency': 0.9,
      });
      final skin = await SkinController.load();
      expect(skin.glassRefraction, 0.7);
      expect(skin.glassTransparency, 0.9);
    });

    test('reset() 把参数与两个开关一起回默认并清盘', () async {
      final skin = SkinController();
      await skin.setGlassRefraction(0.9);
      await skin.setGlassTransparency(0.8);
      await skin.setDockAutoCollapse(false);
      await skin.setShowDockLabels(false);

      await skin.reset();
      expect(skin.glassRefraction, kDefaultGlassRefraction);
      expect(skin.glassTransparency, kDefaultGlassTransparency);
      expect(skin.dockAutoCollapse, isTrue);
      expect(skin.showDockLabels, isTrue);
      // 全局读口也要跟着回默认，否则底栏会停在上一组参数上画。
      expect(kGlassRefraction, kDefaultGlassRefraction);
      expect(kGlassTransparency, kDefaultGlassTransparency);

      final sp = await SharedPreferences.getInstance();
      expect(sp.getDouble(SkinController.keyGlassRefraction), isNull);
      expect(sp.getDouble(SkinController.keyGlassTransparency), isNull);
      expect(sp.getBool(SkinController.keyDockAutoCollapse), isNull);
      expect(sp.getBool(SkinController.keyShowDockLabels), isNull);
    });

    test('reload() 从盘上重读（恢复备份之后走这条）', () async {
      final skin = SkinController();
      final sp = await SharedPreferences.getInstance();
      await sp.setDouble(SkinController.keyGlassRefraction, 0.2);
      await sp.setDouble(SkinController.keyGlassTransparency, 0.75);
      await sp.setBool(SkinController.keyDockAutoCollapse, false);
      await sp.setBool(SkinController.keyShowDockLabels, false);

      await skin.reload();
      expect(skin.glassRefraction, 0.2);
      expect(skin.glassTransparency, 0.75);
      expect(skin.dockAutoCollapse, isFalse);
      expect(skin.showDockLabels, isFalse);
      expect(kGlassRefraction, 0.2);
      expect(kGlassTransparency, 0.75);
    });
  });
  // ── ② 备份：两个液态玻璃键的导出 / 恢复 / 旧键忽略 ──────────────────────
  group('SettingsBackup 液态玻璃键', () {
    test('两个新键都在白名单里并原样往返', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'skin.glass_refraction': 0.83,
        'skin.glass_transparency': 0.12,
        'skin.dock_auto_collapse': false,
        'set.cacheBudgetMb': 2048,
        'set.wifiOnlyPreload': true,
      });
      final body = await backup.exportJson();
      final exported =
          Map<String, Object?>.from(jsonDecode(body) as Map)['prefs']! as Map;
      expect(exported['skin.glass_refraction'], 0.83);
      expect(exported['skin.glass_transparency'], 0.12);
      expect(exported.containsKey('skin.nav_bar_material'), isFalse);

      // 换一台「干净」的设备恢复。
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final restored = await backup.applyJson(body);
      expect(restored.ok, isTrue);
      expect(restored.applied, 5);
      expect(restored.skipped, 0);

      final sp = await SharedPreferences.getInstance();
      expect(sp.getDouble('skin.glass_refraction'), 0.83);
      expect(sp.getDouble('skin.glass_transparency'), 0.12);
      expect(sp.getBool('skin.dock_auto_collapse'), isFalse);
      expect(sp.getInt('set.cacheBudgetMb'), 2048);
      expect(sp.getBool('set.wifiOnlyPreload'), isTrue);
    });

    test('越界的数值被夹到 0..1，整数也认', () async {
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{
            'skin.glass_refraction': 7,
            'skin.glass_transparency': -3,
          },
        }),
      );
      expect(result.applied, 2);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getDouble('skin.glass_refraction'), 1.0);
      expect(sp.getDouble('skin.glass_transparency'), 0.0);
    });

    test('非法值整键拒收：不覆盖本机当前设置', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'skin.glass_refraction': 0.33,
        'set.cacheBudgetMb': 512,
      });
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{
            // 类型不对的折射 / 字符串透明度 / 不在五档里的预算。
            'skin.glass_refraction': 'strong',
            'skin.glass_transparency': 'clear',
            'set.cacheBudgetMb': 300,
          },
        }),
      );

      expect(result.applied, 0);
      expect(result.skipped, 3);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getDouble('skin.glass_refraction'), 0.33);
      expect(sp.getDouble('skin.glass_transparency'), isNull);
      expect(sp.getInt('set.cacheBudgetMb'), 512);
    });

    test('旧备份里的 skin.nav_bar_material 平滑忽略，不报错也不覆盖新键', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'skin.glass_refraction': 0.5,
      });
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{
            'skin.nav_bar_material': 'solid',
            'skin.dock_labels': false,
          },
        }),
      );

      expect(result.ok, isTrue);
      expect(result.applied, 1);
      expect(result.unknown, 1);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getDouble('skin.glass_refraction'), 0.5);
      expect(sp.getString('skin.nav_bar_material'), isNull);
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

  // ── ③ navGlassShell：永远液态玻璃，只有高对比度 / 形变期退化 ─────────────
  group('navGlassShell 只有液态玻璃一条路', () {
    Widget shell({
      LiquidGlassSettings? settings,
      double? refraction,
      double? transparency,
      bool flat = false,
      bool highContrast = false,
    }) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(highContrast: highContrast),
        child: Scaffold(
          body: Center(
            child: navGlassShell(
              dark: false,
              settings: settings,
              refraction: refraction,
              transparency: transparency,
              radius: BorderRadius.circular(28),
              width: 320,
              height: 56,
              flat: flat,
              child: const Center(child: Text('玻璃')),
            ),
          ),
        ),
      ),
    );

    testWidgets('默认：库的 GlassContainer，子树照常挂载', (tester) async {
      await tester.pumpWidget(shell(settings: kNavGlassLight));
      await tester.pump();

      expect(find.byType(GlassContainer), findsWidgets);
      expect(find.byType(SolidNavSurface), findsNothing);
      expect(find.byType(FlatNavSurface), findsNothing);
      expect(find.text('玻璃'), findsOneWidget);
    });

    testWidgets('传折射 / 透明度：壳现算一份（0 折射 → thickness 归零）', (tester) async {
      await tester.pumpWidget(
        shell(refraction: 0.0, transparency: 0.9),
      );
      await tester.pump();

      final pc = tester.widget<GlassContainer>(
        find.byType(GlassContainer).first,
      );
      expect(pc.settings!.thickness, 0.0);
      expect(pc.settings!.refractiveIndex, 1.0);
      expect(pc.settings!.chromaticAberration, 0.0);
      // transparency 0.9 → 浅色 frostOpacity 从 0.90 lerp 到 0.15。
      expect(pc.settings!.frostOpacity, closeTo(0.225, 0.001));
    });

    testWidgets('高对比度：退回 SolidNavSurface，一条离屏层都不留', (tester) async {
      await tester.pumpWidget(
        shell(settings: kNavGlassLight, highContrast: true),
      );
      await tester.pump();

      expect(find.byType(SolidNavSurface), findsOneWidget);
      expect(find.byType(GlassContainer), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('形变途中：FlatNavSurface，不挂玻璃组件', (tester) async {
      await tester.pumpWidget(shell(settings: kNavGlassLight, flat: true));
      await tester.pump();

      expect(find.byType(FlatNavSurface), findsOneWidget);
      expect(find.byType(GlassContainer), findsNothing);
      expect(find.text('玻璃'), findsOneWidget);
    });

    testWidgets('液态玻璃总开关不再影响底栏（老用户升级不吃亏）', (tester) async {
      kGlassHiTrans = false;
      await tester.pumpWidget(shell(settings: kNavGlassLight));
      await tester.pump();

      expect(find.byType(GlassContainer), findsWidgets);
      expect(find.byType(SolidNavSurface), findsNothing);
    });
  });

  // ── ④ MeiloDock：只有液态玻璃一条路，参数来自 SkinScope / 显式入参 ──────
  group('MeiloDock 液态玻璃', () {
    const tabs = <MeiloDockTab>[
      MeiloDockTab(icon: Icons.home_outlined, label: '首页'),
      MeiloDockTab(icon: Icons.explore, label: '发现'),
      MeiloDockTab(icon: Icons.library_music, label: '书库'),
      MeiloDockTab(icon: Icons.settings_outlined, label: '设置'),
    ];

    Future<SkinController> pumpDock(
      WidgetTester tester, {
      double? refraction,
      double? transparency,
      bool showLabels = true,
      ValueChanged<int>? onSelected,
      VoidCallback? onSearch,
      SkinController? skin,
    }) async {
      final controller = skin ?? SkinController();
      await tester.pumpWidget(
        SkinScope(
          controller: controller,
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 400,
                  height: 80,
                  child: MeiloDock(
                    index: 0,
                    dark: false,
                    tabs: tabs,
                    refraction: refraction,
                    transparency: transparency,
                    showLabels: showLabels,
                    morph: const AlwaysStoppedAnimation<double>(0),
                    onSelected: onSelected ?? (_) {},
                    onSearch: onSearch ?? () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return controller;
    }

    testWidgets('永远由库的 GlassTabBar 承载，四格与搜索圆都在', (tester) async {
      await pumpDock(tester);

      expect(find.byType(GlassTabBar), findsOneWidget);
      expect(find.byType(SolidNavSurface), findsNothing);
      expect(find.byType(FlatNavSurface), findsNothing);
      for (final tab in tabs) {
        // 选中格（首页）在库的 GlassTabBar 里会同时挂两份字形（普通 + 选中），
        // 所以只断言「在场」而不锁数量。
        expect(find.text(tab.label), findsWidgets);
      }
      expect(find.byKey(const Key('dock-lightweight-search')), findsOneWidget);
    });

    testWidgets('订阅 SkinScope：皮肤里的折射 / 透明度直接进 GlassTabBar', (tester) async {
      final skin = SkinController(
        glassRefraction: 0.0,
        glassTransparency: 0.9,
      );
      await pumpDock(tester, skin: skin);

      final bar = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
      expect(bar.settings!.thickness, 0.0);
      expect(bar.settings!.frostOpacity, closeTo(0.225, 0.001));
    });

    testWidgets('显式入参覆盖皮肤（外观页预览用）', (tester) async {
      final skin = SkinController(
        glassRefraction: 0.0,
        glassTransparency: 0.9,
      );
      await pumpDock(tester, skin: skin, refraction: 1.0, transparency: 0.0);

      final bar = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
      expect(bar.settings!.thickness, closeTo(54.0, 0.001));
      expect(bar.settings!.refractiveIndex, closeTo(1.52, 0.001));
      expect(bar.settings!.frostOpacity, closeTo(0.90, 0.001));
    });

    testWidgets('点第三格提交 2', (tester) async {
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
