import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_crossfade.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeDeck implements CrossfadeDeck {
  final List<double> volumes = <double>[];
  int playCount = 0;
  int stopCount = 0;
  @override
  bool playing = false;
  String? preparedUrl;
  @override
  Duration get position => Duration.zero;

  @override
  Duration? get duration => const Duration(seconds: 120);

  @override
  Future<void> prepare(String url, [Map<String, String>? headers]) async {
    preparedUrl = url;
    playing = false;
  }

  @override
  Future<void> setVolume(double v) async => volumes.add(v);

  @override
  Future<void> play() async {
    playCount++;
    playing = true;
  }

  @override
  Future<void> pause() async => playing = false;

  @override
  Future<void> stop() async {
    stopCount++;
    playing = false;
  }

  @override
  Future<void> dispose() async => playing = false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EqualPowerCrossfade', () {
    test('边界与中点：等功率曲线，中点功率守恒', () {
      expect(EqualPowerCrossfade.outgoingGain(0), closeTo(1.0, 1e-12));
      expect(EqualPowerCrossfade.incomingGain(0), closeTo(0.0, 1e-12));
      expect(EqualPowerCrossfade.outgoingGain(1), closeTo(0.0, 1e-12));
      expect(EqualPowerCrossfade.incomingGain(1), closeTo(1.0, 1e-12));

      for (final t in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        final out = EqualPowerCrossfade.outgoingGain(t);
        final inc = EqualPowerCrossfade.incomingGain(t);
        expect(out * out + inc * inc, closeTo(1.0, 1e-10),
            reason: 't=$t 的功率必须守恒');
      }
      final mid = EqualPowerCrossfade.outgoingGain(0.5);
      expect(mid, closeTo(math.sqrt(0.5), 1e-10));

      // 越界输入被夹到 [0,1]，不让 NaN / 超大值把音量拉飞。
      expect(EqualPowerCrossfade.outgoingGain(-1), closeTo(1.0, 1e-12));
      expect(EqualPowerCrossfade.incomingGain(9), closeTo(1.0, 1e-12));
      expect(EqualPowerCrossfade.outgoingGain(double.nan), closeTo(1.0, 1e-12));
    });
  });

  group('CrossfadeController', () {
    test('3 秒双轨重叠混音：主轨 1→0、副轨 0→1，结束后 onComplete', () async {
      final deck = FakeDeck();
      final controller = CrossfadeController(deckFactory: () => deck);
      controller.prepareNext('next', const CrossfadeSource('https://x/next.mp3'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.isPreparedFor('next'), isTrue);

      final out = <double>[1.0];
      var complete = 0;
      controller.startCrossfade(
        targetVolume: 1.0,
        duration: const Duration(milliseconds: 300),
        onOutgoingVolume: out.add,
        onComplete: () => complete++,
      );
      await Future<void>.delayed(const Duration(milliseconds: 360));

      expect(deck.playCount, 1);
      expect(out.first, closeTo(1.0, 1e-12));
      expect(out.last, lessThan(0.15));
      expect(out.length, greaterThan(3));
      // 副轨从 0 起、单调爬到 1（最后一次是收尾写回目标音量）。
      expect(deck.volumes.first, closeTo(0.0, 1e-12));
      final fadeIn = deck.volumes.take(deck.volumes.length - 1).toList();
      for (var i = 1; i < fadeIn.length; i++) {
        expect(fadeIn[i], greaterThanOrEqualTo(fadeIn[i - 1]));
      }
      expect(deck.volumes.last, closeTo(1.0, 1e-12));
      expect(complete, 1);
      await controller.dispose();
    });

    test('混音中途 cancel：副轨立即停，不再触发 onComplete（无幽灵声）', () async {
      final deck = FakeDeck();
      final controller = CrossfadeController(deckFactory: () => deck);
      controller.prepareNext('next', const CrossfadeSource('https://x/next.mp3'));
      await Future<void>.delayed(Duration.zero);
      var complete = 0;
      controller.startCrossfade(
        targetVolume: 1.0,
        duration: const Duration(seconds: 3),
        onOutgoingVolume: (_) {},
        onComplete: () => complete++,
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(deck.playing, isTrue);

      controller.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(deck.playing, isFalse);
      expect(deck.stopCount, greaterThanOrEqualTo(1));
      expect(complete, 0);
      expect(controller.isCrossfading, isFalse);
      expect(controller.isPrepared, isFalse);
      await controller.dispose();
    });

    test('Gapless 预准备命中后瞬间起播', () async {
      final deck = FakeDeck();
      final controller = CrossfadeController(deckFactory: () => deck);
      controller.prepareNext('wy:2', const CrossfadeSource('https://x/2.mp3'));
      await Future<void>.delayed(Duration.zero);
      expect(deck.preparedUrl, 'https://x/2.mp3');

      expect(controller.promoteGapless(targetVolume: 0.8), isTrue);
      expect(deck.playCount, 1);
      expect(deck.volumes.last, closeTo(0.8, 1e-12));
      expect(controller.isPreparedFor('wy:2'), isFalse);
      expect(controller.promoteGapless(targetVolume: 0.8), isFalse);
      await controller.dispose();
    });
  });

  group('持久化与备份', () {
    test('AppState clamp + 落盘 + 恢复', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      expect(state.crossFadeSeconds, 0);
      expect(state.gaplessPlayback, isTrue);

      state.markCrossFadeSeconds(99);
      expect(state.crossFadeSeconds, 12);
      state.markCrossFadeSeconds(-5);
      expect(state.crossFadeSeconds, 0);
      state.markCrossFadeSeconds(3);
      state.markGaplessPlayback(false);
      await Future<void>.delayed(Duration.zero);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('set.crossFadeSec'), 3);
      expect(prefs.getBool('set.gaplessPlayback'), isFalse);

      final again = AppState();
      await again.loadSettings();
      expect(again.crossFadeSeconds, 3);
      expect(again.gaplessPlayback, isFalse);
    });

    test('SettingsBackup 白名单、类型与范围校验', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final body = await const SettingsBackup().exportJson();
      final prefs = Map<String, Object?>.from(
        (jsonDecode(body) as Map)['prefs']! as Map,
      );
      expect(prefs.containsKey('set.crossFadeSec'), isFalse);
      expect(prefs.containsKey('set.gaplessPlayback'), isFalse);

      await SharedPreferences.getInstance()
          .then((p) => p.setInt('set.crossFadeSec', 5));
      final exported = Map<String, Object?>.from(
        (jsonDecode(await const SettingsBackup().exportJson()) as Map)['prefs']!
            as Map,
      );
      expect(exported['set.crossFadeSec'], 5);

      final invalid = await const SettingsBackup().applyJson(jsonEncode({
        'app': 'gt_listen',
        'version': 1,
        'prefs': {
          'set.crossFadeSec': 13,
          'set.gaplessPlayback': 'false',
        },
      }));
      expect(invalid.applied, 0);
      expect(invalid.skipped, 2);

      final valid = await const SettingsBackup().applyJson(jsonEncode({
        'app': 'gt_listen',
        'version': 1,
        'prefs': {
          'set.crossFadeSec': 7,
          'set.gaplessPlayback': true,
        },
      }));
      expect(valid.applied, 2);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt('set.crossFadeSec'), 7);
      expect(p.getBool('set.gaplessPlayback'), isTrue);
    });
  });

  testWidgets('设置页滑杆与开关联动 AppState', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    final player = PlayerService(state);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsView(
          state: state,
          palette: CoverPalette.fallback,
          player: player,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final playback = find.text('播放与音质');
    await Scrollable.ensureVisible(tester.element(playback), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(playback);
    await tester.pumpAndSettle();

    final slider = find.byKey(const ValueKey<String>('settings-crossfade-slider'));
    expect(slider, findsOneWidget);
    expect(find.text('关'), findsWidgets);
    expect(find.text('无缝衔接'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('settings-gapless-switch')),
        findsOneWidget);

    final sliderWidget = tester.widget<IosSlider>(
      find.descendant(of: slider, matching: find.byType(IosSlider)),
    );
    // 直接调用滑杆回调：手势命中在 widget 测试里受行内布局影响，
    // 而这里要验的是「拖到某档立即写回 AppState」这条契约。
    sliderWidget.onChanged(6);
    await tester.pumpAndSettle();
    expect(state.crossFadeSeconds, 6);
    expect(find.text('6 秒'), findsWidgets);

    // 播放页现在有六段（多了「音频输出」「有声内容」两组），默认 600dp 视口
    // 装不下：先滚进视野再点，否则 tap 落在屏幕外、开关不会翻。
    await tester.ensureVisible(find.text('无缝衔接'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('无缝衔接'));
    await tester.pumpAndSettle();
    expect(state.gaplessPlayback, isFalse);
  });
}
