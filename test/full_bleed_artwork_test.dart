import 'dart:convert';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/appearance.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/lyrics_view.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:shared_preferences/shared_preferences.dart';

BookAudio fullBleedSong() => BookAudio(
  id: 'm1',
  albumId: 1,
  title: '晴天',
  artist: '周杰伦',
  total: 1,
  cover: '',
  palette: null,
  episodes: [
    Episode(index: 1, rid: 'kw:1', name: '晴天', duration: 215),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const key = SkinController.keyFullBleedCover;
  const backup = SettingsBackup();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('SkinController', () {
    test('默认关闭，切换通知并落盘，重读拿到新值，reset 回到 false', () async {
      final skin = SkinController();
      expect(skin.fullBleedCover, isFalse);

      var notified = 0;
      skin.addListener(() => notified += 1);
      await skin.setFullBleedCover(true);
      expect(skin.fullBleedCover, isTrue);
      expect(notified, 1);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(key), isTrue);
      final reloaded = await SkinController.load();
      expect(reloaded.fullBleedCover, isTrue);

      await skin.setFullBleedCover(true);
      expect(notified, 1, reason: '同值不应重复通知');

      await skin.reset();
      expect(skin.fullBleedCover, isFalse);
      expect((await SharedPreferences.getInstance()).containsKey(key), isFalse);
      expect((await SkinController.load()).fullBleedCover, isFalse);
    });

    test('从磁盘读取已保存的 true', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{key: true});
      final skin = await SkinController.load();
      expect(skin.fullBleedCover, isTrue);
    });
  });

  group('SettingsBackup', () {
    test('白名单导出 true，恢复后写回，错误类型被跳过', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, true);

      final exported = Map<String, Object?>.from(
        (jsonDecode(await backup.exportJson()) as Map)['prefs']! as Map,
      );
      expect(exported[key], isTrue);

      await prefs.setBool(key, false);
      final restored = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': SettingsBackup.appTag,
          'version': SettingsBackup.formatVersion,
          'prefs': <String, Object>{key: true},
        }),
      );
      expect(restored.ok, isTrue);
      expect(restored.applied, 1);
      expect(prefs.getBool(key), isTrue);

      final invalid = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': SettingsBackup.appTag,
          'version': SettingsBackup.formatVersion,
          'prefs': <String, Object>{key: 'true'},
        }),
      );
      expect(invalid.skipped, 1);
      expect(prefs.getBool(key), isTrue, reason: '非法值不许覆盖已有设置');

      final skin = await SkinController.load();
      expect(skin.fullBleedCover, isTrue);
    });
  });

  testWidgets('AppearancePage 渲染全屏大封面开关并能切换控制器', (tester) async {
    final skin = SkinController();
    await tester.pumpWidget(
      MaterialApp(home: AppearancePage(skin: skin)),
    );
    await tester.pump();

    final row = find.byKey(const ValueKey<String>('appearance-full-bleed-cover'));
    expect(row, findsOneWidget);
    expect(find.text('全屏大封面'), findsOneWidget);
    expect(
      find.text('播放页顶部铺满 3:4 封面并与背景自然融合'),
      findsOneWidget,
    );

    final sw = find.descendant(of: row, matching: find.byType(IosSwitch));
    expect(tester.widget<IosSwitch>(sw).value, isFalse);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    final text = find.text('全屏大封面');
    final center = tester.getCenter(text);
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(skin.fullBleedCover, isTrue, reason: '行点击应切换 SkinController');
  });

  AppState freshState() {
    final state = AppState();
    state.db['m1'] = fullBleedSong();
    state.setBook('m1');
    return state;
  }

  Future<void> pumpPlayer(
    WidgetTester tester, {
    required bool fullBleed,
    Size? size,
    bool disableAnimations = false,
    required AppState state,
  }) async {
    if (size != null) {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              Widget child = NowPlaying(
                state: state,
                player: PlayerService(state),
                palette: CoverPalette.fallback,
                dark: true,
                fullBleedCover: fullBleed,
                onClose: () {},
              );
              if (disableAnimations) {
                child = MediaQuery(
                  data: MediaQuery.of(context).copyWith(disableAnimations: true),
                  child: child,
                );
              }
              return child;
            },
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 320));
  }

  testWidgets('关闭时不渲染全出血封面，方形封面仍在', (tester) async {
    await pumpPlayer(tester, fullBleed: false, state: freshState());
    expect(find.byKey(const ValueKey<String>('am-full-bleed-artwork')), findsNothing);
    // 兼容性：默认路径仍有原方形封面几何。
    final plan = AmLayout.playPlan(const Size(800, 600));
    final cover = find.byWidgetPredicate(
      (w) => w is CoverArt && w.expand == false && w.size == plan.side,
    );
    expect(cover, findsWidgets);
  });

  for (final size in const <Size>[Size(360, 640), Size(390, 844)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('开启时全出血封面贴顶满宽、ShaderMask 融合、零溢出：$label', (
      tester,
    ) async {
      final state = freshState();
      await pumpPlayer(tester, fullBleed: true, size: size, state: state);

      final finder = find.byKey(const ValueKey<String>('am-full-bleed-artwork'));
      expect(finder, findsOneWidget);
      final rect = tester.getRect(finder);
      expect(rect.top, 0);
      expect(rect.left, 0);
      expect(rect.width, closeTo(size.width, 0.5));

      final plan = AmLayout.playPlan(size);
      final expectedHeight = (size.width * NowPlaying.fullBleedAspect).clamp(
        0.0,
        plan.controlsTop + 56,
      );
      expect(rect.height, closeTo(expectedHeight, 0.5));

      final shader = tester.widget<ShaderMask>(finder);
      expect(shader.blendMode, BlendMode.dstIn);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('切进歌词态后全出血封面平滑隐退，小封面接管', (tester) async {
    final state = freshState();
    await pumpPlayer(tester, fullBleed: true, state: state);

    final finder = find.byKey(const ValueKey<String>('am-full-bleed-artwork'));
    expect(finder, findsOneWidget);
    expect(
      tester.widget<Opacity>(
        find.ancestor(of: finder, matching: find.byType(Opacity)).first,
      ).opacity,
      1,
    );

    await tester.tap(find.byIcon(AppIcons.lyrics));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final fadingFinder = find.ancestor(
      of: find.byKey(const ValueKey<String>('am-full-bleed-artwork')),
      matching: find.byType(Opacity),
    ).first;
    final fading = tester.widget<Opacity>(fadingFinder);
    expect(fading.opacity, lessThan(1));

    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byKey(const ValueKey<String>('am-full-bleed-artwork')), findsNothing);
    expect(find.byType(LyricsPane), findsOneWidget);
  });

  testWidgets('disableAnimations 时不做 Ken Burns 呼吸变换', (tester) async {
    final state = freshState();
    await pumpPlayer(
      tester,
      fullBleed: true,
      state: state,
      disableAnimations: true,
    );

    final finder = find.byKey(const ValueKey<String>('am-full-bleed-artwork'));
    expect(finder, findsOneWidget);
    final scale = tester.widget<Transform>(
      find.ancestor(of: finder, matching: find.byType(Transform)).first,
    );
    expect(scale.transform.getRow(0)[0], 1);
    expect(scale.transform.getRow(0)[1], 0);
    expect(scale.transform.getRow(1)[0], 0);
    expect(scale.transform.getRow(1)[1], 1);
    expect(scale.transform.getRow(0)[3], 0);
    expect(scale.transform.getRow(1)[3], 0);
  });
}
