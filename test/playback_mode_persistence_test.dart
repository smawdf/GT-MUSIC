import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/state.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'player_service_test.dart' show FakeJustAudioPlatform;

class _DelayedModeStore extends InMemorySharedPreferencesStore {
  _DelayedModeStore() : super.withData({});
  final entered = Completer<void>();
  final release = Completer<void>();
  bool delayed = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.set.playMode' && !delayed) {
      delayed = true;
      entered.complete();
      await release.future;
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    JustAudioPlatform.instance = FakeJustAudioPlatform();
  });

  PlayerService serviceFor(AppState state) {
    final service = PlayerService(state, audioCache: false);
    addTearDown(service.dispose);
    return service;
  }

  for (final repeat in RepeatMode.values) {
    for (final shuffle in [false, true]) {
      test('queue ${repeat.name}, shuffle=$shuffle survives a new player', () async {
        final state = AppState();
        final player = serviceFor(state);
        // Start from a different mode so every case exercises the queue listener.
        player.setMode(repeat == RepeatMode.all ? 'one' : 'all');
        state.queue.setPlaybackMode(repeat: repeat, shuffle: shuffle);
        expect(player.mode, state.queue.legacyMode);
        expect(
          player.modeLabel,
          contains(
            repeat == RepeatMode.one
                ? '单回循环'
                : repeat == RepeatMode.off
                ? '播完即停'
                : shuffle
                ? '随机播放'
                : '顺序连播全集',
          ),
        );
        // restoreMode waits for pending mode writes before reading preferences.
        await player.restoreMode();
        final restored = AppState();
        final nextPlayer = serviceFor(restored);
        await nextPlayer.restoreMode();
        expect(restored.queue.repeat, repeat);
        expect(restored.queue.shuffle, shuffle);
        expect(nextPlayer.mode, player.mode);
      });
    }
  }

  test('queue buttons update player and saved mode without setMode', () async {
    final state = AppState();
    final player = serviceFor(state);
    state.queue.cycleRepeat();
    expect(player.mode, 'one');
    state.queue.toggleShuffle();
    expect(player.modeLabel, '随机播放 · 单回循环');
    await player.restoreMode();
    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('set.queueMode')!), {
      'repeat': 'one',
      'shuffle': true,
    });
    expect(state.queue.repeat, RepeatMode.one);
    expect(state.queue.shuffle, isTrue);
  });

  test(
    'rapid mode changes cannot be overwritten by delayed older writes',
    () async {
      final store = _DelayedModeStore();
      SharedPreferencesStorePlatform.instance = store;
      final state = AppState();
      final player = serviceFor(state);
      player.setMode('one');
      await store.entered.future;
      state.queue.setPlaybackMode(repeat: RepeatMode.off, shuffle: true);
      store.release.complete();
      await player.restoreMode();
      final restored = AppState();
      await serviceFor(restored).restoreMode();
      expect(restored.queue.repeat, RepeatMode.off);
      expect(restored.queue.shuffle, isTrue);
    },
  );

  test('user mode change wins over an in-flight startup restore', () async {
    SharedPreferences.setMockInitialValues({'set.playMode': 'one'});
    final state = AppState();
    final player = serviceFor(state);
    final restoring = player.restoreMode();
    player.setMode('shuffle');
    await restoring;
    expect(state.queue.shuffle, isTrue);
    expect(state.queue.repeat, RepeatMode.all);
  });

  for (final encoded in [
    null,
    '{broken',
    '{"repeat":"unknown","shuffle":true}',
  ]) {
    test('legacy mode restores when queue mode is $encoded', () async {
      SharedPreferences.setMockInitialValues({
        'set.playMode': 'one',
        'set.queueMode': ?encoded,
      });
      final state = AppState();
      final player = serviceFor(state);
      await player.restoreMode();
      expect(player.mode, 'one');
      expect(state.queue.repeat, RepeatMode.one);
      expect(state.queue.shuffle, isFalse);
    });
  }

  test('backup round trip retains independent repeat and shuffle', () async {
    const backup = SettingsBackup();
    final original = jsonEncode({'repeat': 'off', 'shuffle': true});
    SharedPreferences.setMockInitialValues({'set.queueMode': original});
    final exported = await backup.exportJson();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('set.queueMode');
    await backup.applyJson(exported);
    final restored = AppState();
    await serviceFor(restored).restoreMode();
    expect(restored.queue.repeat, RepeatMode.off);
    expect(restored.queue.shuffle, isTrue);
  });

  test('legacy backup replaces existing independent queue mode', () async {
    SharedPreferences.setMockInitialValues({
      'set.queueMode': jsonEncode({'repeat': 'off', 'shuffle': true}),
    });
    await const SettingsBackup().applyJson(
      jsonEncode({
        'app': 'gt_listen',
        'version': 1,
        'prefs': {'set.playMode': 'one'},
      }),
    );
    final restored = AppState();
    await serviceFor(restored).restoreMode();
    expect(restored.queue.repeat, RepeatMode.one);
    expect(restored.queue.shuffle, isFalse);
  });

  test('legacy fallback wins over a malformed imported queue mode', () async {
    SharedPreferences.setMockInitialValues({
      'set.queueMode': jsonEncode({'repeat': 'off', 'shuffle': true}),
    });
    await const SettingsBackup().applyJson(
      jsonEncode({
        'app': 'gt_listen',
        'version': 1,
        'prefs': {'set.playMode': 'one', 'set.queueMode': '{bad'},
      }),
    );
    final restored = AppState();
    await serviceFor(restored).restoreMode();
    expect(restored.queue.repeat, RepeatMode.one);
    expect(restored.queue.shuffle, isFalse);
  });

  test('valid imported queue mode wins over legacy play mode', () async {
    final modern = jsonEncode({'repeat': 'off', 'shuffle': true});
    SharedPreferences.setMockInitialValues({'set.queueMode': modern});
    await const SettingsBackup().applyJson(
      jsonEncode({
        'app': 'gt_listen',
        'version': 1,
        'prefs': {
          'set.playMode': 'one',
          'set.queueMode': modern,
        },
      }),
    );
    final restored = AppState();
    await serviceFor(restored).restoreMode();
    expect(restored.queue.repeat, RepeatMode.off);
    expect(restored.queue.shuffle, isTrue);
  });

  test('legacy restore disables autoPlay left by a live old setting', () async {
    SharedPreferences.setMockInitialValues({
      'set.queueMode': jsonEncode({
        'repeat': 'off',
        'shuffle': true,
        'autoPlay': true,
      }),
    });
    final state = AppState();
    final player = serviceFor(state);
    await player.restoreMode();
    await player.restoreMode();
    expect(state.queue.autoPlay, isTrue);
    await const SettingsBackup().applyJson(
      jsonEncode({
        'app': 'gt_listen',
        'version': 1,
        'prefs': {'set.playMode': 'one'},
      }),
    );
    await player.restoreMode();
    expect(player.mode, 'one');
    expect(state.queue.autoPlay, isFalse);
  });
}
