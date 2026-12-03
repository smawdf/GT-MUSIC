import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_eq.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/eq_page.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeAudioEqBackend extends AudioEqBackend {
  final List<({int? sessionId, EqPreset preset, List<double> bands})> eqCalls =
      <({int? sessionId, EqPreset preset, List<double> bands})>[];
  final List<({int? sessionId, bool enabled})> soundCheckCalls =
      <({int? sessionId, bool enabled})>[];

  @override
  Future<void> applyEq({
    required int? sessionId,
    required EqPreset preset,
    required List<double> customBandsDb,
  }) async {
    eqCalls.add(
      (
        sessionId: sessionId,
        preset: preset,
        bands: List<double>.of(customBandsDb),
      ),
    );
  }

  @override
  Future<void> applySoundCheck({
    required int? sessionId,
    required bool enabled,
  }) async {
    soundCheckCalls.add((sessionId: sessionId, enabled: enabled));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('EqPreset', () {
    test('全部预设 5 段、dB 合法、id/label 唯一', () {
      expect(EqPreset.values.length, 15);
      final ids = <String>{};
      final labels = <String>{};
      for (final p in EqPreset.values) {
        expect(p.bandsDb.length, kEqBandCount, reason: '${p.id} 段数不对');
        expect(ids.add(p.id), isTrue, reason: 'id 重复: ${p.id}');
        expect(labels.add(p.label), isTrue, reason: 'label 重复: ${p.label}');
        for (final db in p.bandsDb) {
          expect(db, inInclusiveRange(kEqBandMinDb, kEqBandMaxDb));
        }
      }
    });

    test('fromId 认所有合法 id，未知值回落 off，isValidId 拒绝非法值', () {
      for (final p in EqPreset.values) {
        expect(EqPreset.fromId(p.id), p);
        expect(EqPreset.isValidId(p.id), isTrue);
      }
      expect(EqPreset.fromId('does-not-exist'), EqPreset.off);
      expect(EqPreset.fromId(null), EqPreset.off);
      expect(EqPreset.isValidId('does-not-exist'), isFalse);
      expect(EqPreset.isValidId(null), isFalse);
    });
  });

  group('soundCheckGain', () {
    test('关闭恒 1.0，零副作用', () {
      for (final rid in <String>['', 'wy:1', 'v123', 'e9']) {
        expect(
          soundCheckGain(
            enabled: false,
            rid: rid,
            trackLoudnessDb: -6,
          ),
          1.0,
        );
      }
    });

    test('有实测响度：按 -14 LUFS 折算并夹在 [0.45, 1.0]', () {
      // 比目标响 6 dB → 10^(-6/20) ≈ 0.501
      final loud = soundCheckGain(
        enabled: true,
        rid: 'wy:1',
        trackLoudnessDb: -8,
      );
      expect(loud, closeTo(0.501, 0.002));
      expect(loud, inInclusiveRange(0.45, 1.0));

      // 比目标轻：不放大，保持 1.0
      expect(
        soundCheckGain(enabled: true, rid: 'wy:1', trackLoudnessDb: -20),
        1.0,
      );
      // 极端响度：夹到 0.45
      expect(
        soundCheckGain(enabled: true, rid: 'wy:1', trackLoudnessDb: 20),
        0.45,
      );
    });

    test('无实测响度：按平台归一化，全部落在 [0.78, 1.0]', () {
      for (final rid in <String>['', 'e123', 'v999', 'wy:1', 'qq:2', 'kg:3']) {
        final g = soundCheckGain(enabled: true, rid: rid);
        expect(g, inInclusiveRange(0.78, 1.0), reason: '$rid → $g');
      }
      expect(
        soundCheckGain(enabled: true, rid: 'v1'),
        lessThan(soundCheckGain(enabled: true, rid: 'wy:1')),
      );
    });
  });

  group('AudioEqBridge', () {
    test('注入假后端：sessionId / 预设 / 开关都正确下发', () async {
      final fake = FakeAudioEqBackend();
      final bridge = AudioEqBridge(backend: fake);

      await bridge.updateSessionId(123);
      // 新会话会重放当前默认状态（关闭 / 平坦），这是设计行为。
      expect(fake.eqCalls, hasLength(1));
      expect(fake.eqCalls.last.preset, EqPreset.off);
      expect(fake.eqCalls.last.sessionId, 123);
      expect(fake.soundCheckCalls, hasLength(1));
      expect(fake.soundCheckCalls.last.enabled, isFalse);
      expect(fake.soundCheckCalls.last.sessionId, 123);

      await bridge.applyEq(
        preset: EqPreset.custom,
        customBandsDb: const <double>[1, 2, 3, 4, 5],
      );
      expect(fake.eqCalls.last.preset, EqPreset.custom);
      expect(fake.eqCalls.last.sessionId, 123);
      expect(fake.eqCalls.last.bands, <double>[1, 2, 3, 4, 5]);

      await bridge.applySoundCheck(enabled: true);
      expect(fake.soundCheckCalls.last.enabled, isTrue);
      expect(fake.soundCheckCalls.last.sessionId, 123);

      // 换 session 后重放当前状态
      await bridge.updateSessionId(456);
      expect(fake.eqCalls.last.sessionId, 456);
      expect(fake.soundCheckCalls.last.sessionId, 456);
      await bridge.updateSessionId(null);
      expect(bridge.sessionId, isNull);
    });

    test('无效 sessionId 不下发，自定义频段被夹到合法范围', () async {
      final fake = FakeAudioEqBackend();
      final bridge = AudioEqBridge(backend: fake);
      await bridge.updateSessionId(0);
      await bridge.applyEq(preset: EqPreset.off);
      expect(fake.eqCalls, isEmpty);

      await bridge.updateSessionId(7);
      await bridge.applyEq(
        preset: EqPreset.custom,
        customBandsDb: const <double>[99, -99, double.nan, 1, 2, 3],
      );
      expect(
        fake.eqCalls.last.bands,
        <double>[12, -12, 0, 1, 2],
      );
    });

    test('默认后端在非 Android（flutter_tester）环境静默无异常', () async {
      final bridge = AudioEqBridge();
      await bridge.updateSessionId(9);
      await bridge.applyEq(preset: EqPreset.pop);
      await bridge.applySoundCheck(enabled: true);
    });
  });

  group('AppState / SettingsBackup', () {
    test('落盘后新 AppState 能读回三项音效设置，非法值被拒绝', () async {
      final state = AppState();
      state.markSoundCheck(true);
      state.markEqPreset('rock');
      state.markEqBands(const <double>[1, -2, 3, -4, 5]);
      await Future<void>.delayed(Duration.zero);

      final again = AppState();
      await again.loadSettings();
      expect(again.soundCheck, isTrue);
      expect(again.eqPreset, 'custom');
      expect(again.eqBands, <double>[1, -2, 3, -4, 5]);

      state.markEqPreset('pop');
      expect(state.eqPreset, 'pop');
      expect(state.eqBands, EqPreset.pop.bandsDb);

      SharedPreferences.setMockInitialValues(<String, Object>{
        'set.eqPreset': 'not-a-preset',
        'set.eqBands': '[1,2,3]',
      });
      final dirty = AppState();
      await dirty.loadSettings();
      expect(dirty.eqPreset, 'off');
      expect(dirty.eqBands, <double>[0, 0, 0, 0, 0]);
    });

    test('备份白名单导出/恢复三项设置，非法值跳过而不覆盖', () async {
      const backup = SettingsBackup();
      final state = AppState();
      state.markSoundCheck(true);
      state.markEqPreset('jazz');
      await Future<void>.delayed(Duration.zero);

      final body = await backup.exportJson();
      final exported = (jsonDecode(body) as Map)['prefs'] as Map;
      expect(exported['set.soundCheck'], isTrue);
      expect(exported['set.eqPreset'], 'jazz');
      expect(exported.containsKey('set.eqBands'), isTrue);

      // 只恢复三项音效键，避免把上一条测试残余的其他设置也数进来。
      final audioFxBackup = jsonEncode(<String, Object>{
        'app': 'gt_listen',
        'version': 1,
        'prefs': <String, Object>{
          for (final key in const <String>[
            'set.soundCheck',
            'set.eqPreset',
            'set.eqBands',
          ])
            if (exported.containsKey(key)) key: exported[key]!,
        },
      });
      final p = await SharedPreferences.getInstance();
      await p.setBool('set.soundCheck', false);
      await p.setString('set.eqPreset', 'off');
      final restored = await backup.applyJson(audioFxBackup);
      expect(restored.applied, 3);
      expect(p.getBool('set.soundCheck'), isTrue);
      expect(p.getString('set.eqPreset'), 'jazz');

      final invalid = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{
            'set.eqPreset': 'bogus',
            'set.eqBands': '[0,0,0,0,99]',
            'set.soundCheck': 'true',
          },
        }),
      );
      expect(invalid.skipped, 3);
      expect(p.getString('set.eqPreset'), 'jazz');
    });
  });

  group('EqPage / SettingsView', () {
    Future<void> pumpSettings(WidgetTester tester, AppState state) {
      // 只让 SettingsView 拿到播放器引用；不 init()，所以不会订阅 just_audio 通道。
      final player = PlayerService(state);
      return tester.pumpWidget(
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
    }

    Future<void> pumpEqPage(WidgetTester tester, AppState state) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: EqPage(state: state)),
            ),
          ),
        );

    testWidgets('设置页有音量平衡开关与 EQ 入口，点击行尾预设名进入 EQ 页', (
      tester,
    ) async {
      final state = AppState();
      await pumpSettings(tester, state);
      await tester.pumpAndSettle();

      // 一级目录只有「均衡器与音效」入口，均衡器开关与音量平衡都在 EqPage 内。
      final eqKey = find.byKey(
        const ValueKey<String>('settings-root-eq-entry'),
      );
      expect(eqKey, findsOneWidget);
      await Scrollable.ensureVisible(tester.element(eqKey), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(eqKey);
      await tester.pumpAndSettle();

      expect(find.byType(EqPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('eq-master-switch')),
        findsOneWidget,
      );
      expect(find.text('启用均衡器'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('settings-sound-check-switch')),
        findsOneWidget,
      );
      expect(find.text('音量平衡'), findsOneWidget);
      expect(find.text('5 段均衡调节'), findsOneWidget);
      expect(find.text('60 Hz'), findsOneWidget);
      expect(find.text('14 kHz'), findsOneWidget);
      // 5 根**竖向数轴推子**（不是横向 IosSlider）：曲线与推子同一套坐标系。
      expect(find.byType(EqBandFader), findsNWidgets(kEqBandCount));
    });

    testWidgets('选择预设、拖动竖向推子切自定义并回写 AppState', (tester) async {
      final state = AppState();
      await pumpEqPage(tester, state);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('流行'));
      await tester.tap(find.text('流行'));
      await tester.pumpAndSettle();
      expect(state.eqPreset, 'pop');
      expect(state.eqBands, EqPreset.pop.bandsDb);

      final band2 = find.byKey(const ValueKey<String>('eq-band-2'));
      // `eq-band-N` 就挂在推子自己身上（不是它的祖先），所以直接取这个 widget。
      final fader = tester.widget<EqBandFader>(band2);
      // EQ 已开（选了「流行」）：推子可拖，读数就是当前 dB。
      expect(fader.value, EqPreset.pop.bandsDb[2]);

      // 轨道自己带 key：纵向拖动必须落在它的手势区内，否则会被外层
      // SingleChildScrollView 的竖直滚动抢走。
      final track = find.byKey(const ValueKey<String>('eq-band-track-2'));
      await tester.ensureVisible(track);
      await tester.pumpAndSettle();
      await tester.dragFrom(tester.getCenter(track), const Offset(0, -60));
      await tester.pumpAndSettle();

      expect(state.eqPreset, 'custom');
      expect(state.eqBands.length, kEqBandCount);
      expect(state.eqBands[2], greaterThan(0));
    });

    testWidgets('音量平衡开关立即改变 state 并写盘', (tester) async {
      final state = AppState();
      await pumpSettings(tester, state);
      await tester.pumpAndSettle();

      expect(state.soundCheck, isFalse);
      // 音量平衡现在收在 EqPage 里，先点目录里的「均衡器与音效」进去。
      final entry = find.byKey(
        const ValueKey<String>('settings-root-eq-entry'),
      );
      await Scrollable.ensureVisible(tester.element(entry), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();

      final row = find.text('音量平衡');
      await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(state.soundCheck, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('set.soundCheck'), isTrue);
    });
  });
}
