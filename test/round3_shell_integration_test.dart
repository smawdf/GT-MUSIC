import 'dart:convert';

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/core/anim_scope.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/main.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/home.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 第三批总装联调的契约：共享歌词控制器 / 轻量进度时钟 / 生命周期间联动。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const BookAudio fixture = BookAudio(
    id: 'fixture',
    title: 'Fixture',
    artist: 'Fixture',
    albumId: 1,
    cover: '',
    palette: CoverPalette.fallback,
    total: 1,
    episodes: <Episode>[
      Episode(index: 1, rid: 'fixture', name: 'Fixture', duration: 240),
    ],
  );

  group('歌词自动转简体（lyricSimplified）', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('默认开；setLyricSimplified 写盘 + 广播 + 同步共享控制器', () async {
      final state = AppState();
      addTearDown(state.dispose);
      var structural = 0;
      state.structuralChanges.addListener(() => structural += 1);

      expect(state.lyricSimplified, isTrue, reason: '默认开，与引入前行为一致');
      expect(state.activeLyrics.simplified, isTrue);

      await state.setLyricSimplified(false);
      expect(state.lyricSimplified, isFalse);
      expect(state.activeLyrics.simplified, isFalse, reason: '播放页与播放条当场换字');
      expect(structural, 1, reason: '设置项变了要重画依赖它的页面');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(AppState.keyLyricSimplified), isFalse);

      // 同值重复设置：不写盘、也不再广播。
      await state.setLyricSimplified(false);
      expect(structural, 1);
    });

    test('冷启动从盘上读回，并同步给共享控制器', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AppState.keyLyricSimplified: false,
      });
      final state = AppState();
      addTearDown(state.dispose);
      await state.loadSettings();
      expect(state.lyricSimplified, isFalse);
      expect(state.activeLyrics.simplified, isFalse);
    });

    test('备份导出认这一项；导入时 bool 校验，脏类型直接跳过', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AppState.keyLyricSimplified: false,
      });
      const backup = SettingsBackup();
      final body = await backup.exportJson();
      final exported = Map<String, Object?>.from(
        (jsonDecode(body) as Map)['prefs']! as Map,
      );
      expect(exported[AppState.keyLyricSimplified], isFalse);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(AppState.keyLyricSimplified, true);
      final restored = await backup.applyJson(body);
      expect(restored.ok, isTrue);
      expect(prefs.getBool(AppState.keyLyricSimplified), isFalse);

      final dirty = await backup.applyJson(
        jsonEncode(<String, Object?>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object?>{AppState.keyLyricSimplified: 'yes'},
        }),
      );
      expect(dirty.skipped, 1);
      expect(
        prefs.getBool(AppState.keyLyricSimplified),
        isFalse,
        reason: '字符串 "yes" 不许覆盖掉一个合法 bool',
      );
    });
  });

  group('positionListenable', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('跟着每一次 position 写入走，但不惊动 structuralChanges', () async {
      final state = AppState();
      addTearDown(state.dispose);
      state.db['fixture'] = fixture;
      state.setBook('fixture');

      var structural = 0;
      var ticks = 0;
      state.structuralChanges.addListener(() => structural += 1);
      state.positionListenable.addListener(() => ticks += 1);

      state.markProgress(
        const Duration(seconds: 10),
        const Duration(seconds: 240),
      );
      // 时长第一次落定 → 这条算结构变化（既有契约不变）。
      final structuralAfterDuration = structural;
      expect(state.positionListenable.value, const Duration(seconds: 10));

      state.markProgress(
        const Duration(seconds: 11),
        const Duration(seconds: 240),
      );
      expect(state.position, const Duration(seconds: 11));
      expect(state.positionListenable.value, const Duration(seconds: 11));
      expect(ticks, greaterThanOrEqualTo(2));
      expect(
        structural,
        structuralAfterDuration,
        reason: '纯进度 tick 不该广播结构变化（否则整页树又要重建）',
      );

      // 旧调用方 / 单测直写字段：两份时钟仍然同源。
      state.position = const Duration(seconds: 30);
      expect(state.positionListenable.value, const Duration(seconds: 30));
    });

    test('切集归零也同步，歌词控制器拿到同一份进度', () async {
      final state = AppState();
      addTearDown(state.dispose);
      state.db['fixture'] = fixture;
      state.setBook('fixture');
      state.markProgress(
        const Duration(seconds: 42),
        const Duration(seconds: 240),
      );
      expect(state.activeLyrics.position, const Duration(seconds: 42));

      state.setEpisode(1);
      expect(state.positionListenable.value, Duration.zero);
      expect(state.activeLyrics.position, Duration.zero);
    });
  });

  group('退后台冻结', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'set.lxSeedVersion': 999,
      });
    });

    Future<void> pumpShell(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final theme = ThemeController(initialMode: ThemeMode.light);
      final mode = ModeController();
      addTearDown(theme.dispose);
      addTearDown(mode.dispose);
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          child: ModeScope(
            controller: mode,
            child: PingshuApp(themeController: theme),
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('全局推页动效是 Cupertino（Apple Music 手感）', (tester) async {
      await pumpShell(tester);
      final theme = Theme.of(tester.element(find.byType(HomeView)));
      expect(
        theme.pageTransitionsTheme.builders[TargetPlatform.android],
        isA<CupertinoPageTransitionsBuilder>(),
      );
      expect(
        theme.pageTransitionsTheme.builders[TargetPlatform.iOS],
        isA<CupertinoPageTransitionsBuilder>(),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('inactive / paused 冻结全 App，resumed 重新起表', (tester) async {
      await pumpShell(tester);
      final ctx = tester.element(find.byType(HomeView));
      expect(appInForeground.value, isTrue);
      expect(TickerMode.getValuesNotifier(ctx).value.enabled, isTrue);

      // 从播放页上滑进多任务栏的那一下就是 inactive —— 必须当场冻住。
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(appInForeground.value, isFalse);
      expect(
        TickerMode.getValuesNotifier(tester.element(find.byType(HomeView))).value.enabled,
        isFalse,
        reason: '整棵页面树的 Ticker 总闸要一起关',
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(appInForeground.value, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(appInForeground.value, isTrue);
      expect(
        TickerMode.getValuesNotifier(tester.element(find.byType(HomeView))).value.enabled,
        isTrue,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
