import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/network_type.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/appearance.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('resolveQualityForNetwork', () {
    test('Wi-Fi 下即便开了省流也不降档', () {
      for (final transport in [
        NetworkTransport.wifi,
        NetworkTransport.other,
      ]) {
        expect(
          resolveQualityForNetwork(
            preferred: MusicQuality.master,
            cellularSaver: true,
            cellularLimit: MusicQuality.k320,
            transport: transport,
          ),
          MusicQuality.master,
        );
      }
    });

    test('关闭省流时蜂窝网络也不降档', () {
      expect(
        resolveQualityForNetwork(
          preferred: MusicQuality.flac,
          cellularSaver: false,
          cellularLimit: MusicQuality.k320,
          transport: NetworkTransport.cellular,
        ),
        MusicQuality.flac,
      );
    });

    test('移动网络 + 省流时封顶到 cellularLimit', () {
      expect(
        resolveQualityForNetwork(
          preferred: MusicQuality.master,
          cellularSaver: true,
          cellularLimit: MusicQuality.k320,
          transport: NetworkTransport.cellular,
        ),
        MusicQuality.k320,
      );
      expect(
        resolveQualityForNetwork(
          preferred: MusicQuality.flac,
          cellularSaver: true,
          cellularLimit: MusicQuality.k128,
          transport: NetworkTransport.cellular,
        ),
        MusicQuality.k128,
      );
    });

    test('原档低于上限时不抬升', () {
      expect(
        resolveQualityForNetwork(
          preferred: MusicQuality.k128,
          cellularSaver: true,
          cellularLimit: MusicQuality.k320,
          transport: NetworkTransport.cellular,
        ),
        MusicQuality.k128,
      );
      expect(
        resolveQualityForNetwork(
          preferred: MusicQuality.k320,
          cellularSaver: true,
          cellularLimit: MusicQuality.flac,
          transport: NetworkTransport.cellular,
        ),
        MusicQuality.k320,
      );
    });
  });

  test('PlatformNetworkTypeBackend 非 Android 环境安全返回 wifi', () async {
    // flutter_tester 在 Windows 上跑，Platform.isAndroid == false；
    // 这里绝不调用未注册的 MethodChannel（否则会卡死/抛 MissingPluginException）。
    final backend = PlatformNetworkTypeBackend();
    expect(await backend.current(), NetworkTransport.wifi);
  });

  test('PlayerService.qualityOf 按注入的网络后端封顶', () async {
    final state = AppState();
    state.musicQualitySpec = 'wy:master';
    final player = PlayerService(
      state,
      networkBackend: _FakeNetworkBackend(NetworkTransport.cellular),
    );
    await player.refreshNetworkTransport();
    expect(player.qualityOf('wy:123'), MusicQuality.master);
    state.markCellularDataSaver(true);
    expect(player.qualityOf('wy:123'), MusicQuality.k320);
    state.markCellularQuality(MusicQuality.k128);
    expect(player.qualityOf('wy:123'), MusicQuality.k128);
    // 不要 await player.dispose()：Windows flutter_tester 会卡死。
  });

  group('AppState 持久化与私密听歌', () {
    test('三个键写盘并能重新读回', () async {
      final state = AppState();
      state.markCellularDataSaver(true);
      state.markCellularQuality(MusicQuality.flac);
      state.markPauseListeningHistory(true);
      await Future<void>.delayed(Duration.zero);

      final again = AppState();
      await again.loadSettings();
      expect(again.cellularDataSaver, isTrue);
      expect(again.cellularQuality, MusicQuality.flac);
      expect(again.pauseListeningHistory, isTrue);
    });

    test('默认值与非法档位回落', () async {
      final state = AppState();
      await state.loadSettings();
      expect(state.cellularDataSaver, isFalse);
      expect(state.cellularQuality, MusicQuality.k320);
      expect(state.pauseListeningHistory, isFalse);

      SharedPreferences.setMockInitialValues(<String, Object>{
        'set.cellularQuality': 'not-a-quality',
      });
      final bad = AppState();
      await bad.loadSettings();
      expect(bad.cellularQuality, MusicQuality.k320);
    });

    test('暂停历史时 touchHistory 跳过，关闭后恢复写入', () async {
      final state = AppState();
      state.db['m1'] = const BookAudio(
        id: 'm1',
        title: '晴天',
        artist: '周杰伦',
        albumId: 1,
        cover: '',
        palette: null,
        total: 1,
        episodes: [
          Episode(index: 1, rid: 'wy:1', name: '晴天', duration: 215),
        ],
      );
      state.setBook('m1');

      state.markPauseListeningHistory(true);
      state.history.clear();
      state.touchHistory();
      expect(state.history, isEmpty);

      state.markPauseListeningHistory(false);
      state.touchHistory();
      expect(state.history.length, 1);
      expect(state.history.first.id, 'm1');
    });
  });

  group('SkinController.animatedArt', () {
    test('默认 true，可切换落盘、重读与 reset 回到 true', () async {
      final skin = SkinController();
      expect(skin.animatedArt, isTrue);
      var notified = 0;
      skin.addListener(() => notified++);

      await skin.setAnimatedArt(false);
      expect(skin.animatedArt, isFalse);
      expect(notified, 1);
      await skin.setAnimatedArt(false);
      expect(notified, 1, reason: '同值不应重复通知');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(SkinController.animatedArtKey), isFalse);
      final reloaded = await SkinController.load();
      expect(reloaded.animatedArt, isFalse);

      await skin.reset();
      expect(skin.animatedArt, isTrue);
      expect(
        (await SharedPreferences.getInstance())
            .containsKey(SkinController.animatedArtKey),
        isFalse,
      );
    });

    test('load 读回已落盘的 false', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        SkinController.animatedArtKey: false,
      });
      final skin = await SkinController.load();
      expect(skin.animatedArt, isFalse);
    });
  });

  group('SettingsBackup 新键', () {
    const backup = SettingsBackup();

    test('导出/恢复四个新键，非法值被拒绝', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('set.cellularSaver', true);
      await prefs.setString('set.cellularQuality', 'flac');
      await prefs.setBool('set.pauseHistory', true);
      await prefs.setBool(SkinController.animatedArtKey, false);

      final exported = Map<String, Object?>.from(
        (jsonDecode(await backup.exportJson()) as Map)['prefs']! as Map,
      );
      expect(exported['set.cellularSaver'], isTrue);
      expect(exported['set.cellularQuality'], 'flac');
      expect(exported['set.pauseHistory'], isTrue);
      expect(exported[SkinController.animatedArtKey], isFalse);

      await prefs.setBool('set.cellularSaver', false);
      await prefs.setString('set.cellularQuality', 'k128');
      await prefs.setBool('set.pauseHistory', false);
      await prefs.setBool(SkinController.animatedArtKey, true);
      final restored = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': SettingsBackup.appTag,
          'version': SettingsBackup.formatVersion,
          'prefs': exported,
        }),
      );
      expect(restored.ok, isTrue);
      expect(restored.applied, 4);
      expect(prefs.getBool('set.cellularSaver'), isTrue);
      expect(prefs.getString('set.cellularQuality'), 'flac');
      expect(prefs.getBool('set.pauseHistory'), isTrue);
      expect(prefs.getBool(SkinController.animatedArtKey), isFalse);

      final invalid = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': SettingsBackup.appTag,
          'version': SettingsBackup.formatVersion,
          'prefs': <String, Object>{
            'set.cellularSaver': 'true',
            'set.cellularQuality': 'bogus',
            'set.pauseHistory': 1,
            SkinController.animatedArtKey: 'false',
          },
        }),
      );
      expect(invalid.skipped, 4);
      expect(prefs.getBool('set.cellularSaver'), isTrue);
      expect(prefs.getString('set.cellularQuality'), 'flac');
      expect(prefs.getBool('set.pauseHistory'), isTrue);
      expect(prefs.getBool(SkinController.animatedArtKey), isFalse);
    });
  });

  testWidgets('AppearancePage 渲染并可切换动态封面开关', (tester) async {
    final skin = SkinController();
    await tester.pumpWidget(MaterialApp(home: AppearancePage(skin: skin)));
    await tester.pump();

    final row = find.byKey(const ValueKey<String>('appearance-animated-art'));
    expect(row, findsOneWidget);
    expect(find.text('动态封面'), findsOneWidget);
    expect(
      find.text('专辑、歌手与播放页封面缓慢呼吸，关闭更省电'),
      findsOneWidget,
    );
    final sw = find.descendant(of: row, matching: find.byType(IosSwitch));
    expect(tester.widget<IosSwitch>(sw).value, isTrue);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('动态封面'));
    await tester.pumpAndSettle();
    expect(skin.animatedArt, isFalse);
  });

  testWidgets('播放与音质板块：移动网络限制音质与最高音质都在且可切换省流', (tester) async {
    final state = AppState();
    final player = PlayerService(state);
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
    await tester.tap(find.text('播放与音质'));
    await tester.pumpAndSettle();

    final saver = find.byKey(const ValueKey<String>('settings-cellular-saver'));
    final quality = find.byKey(
      const ValueKey<String>('settings-cellular-quality'),
    );
    expect(saver, findsOneWidget);
    expect(quality, findsOneWidget);
    expect(find.text('移动网络限制音质'), findsOneWidget);
    expect(find.text('移动网络最高音质'), findsOneWidget);
    // 暂停历史已迁到「数据与隐私」，不在这个板块里。
    expect(find.byKey(const ValueKey<String>('settings-pause-history')), findsNothing);

    await tester.ensureVisible(saver);
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动网络限制音质'));
    await tester.pumpAndSettle();
    expect(state.cellularDataSaver, isTrue);
    // 不要 await player.dispose()。
  });

  testWidgets('数据与隐私板块：暂停记录听歌历史在此且可切换', (tester) async {
    final state = AppState();
    final player = PlayerService(state);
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
    final dataGroup = find.text('数据与隐私');
    await tester.ensureVisible(dataGroup);
    await tester.pumpAndSettle();
    await tester.tap(dataGroup);
    await tester.pumpAndSettle();

    final pause = find.byKey(const ValueKey<String>('settings-pause-history'));
    expect(pause, findsOneWidget);
    expect(find.text('暂停记录听歌历史'), findsOneWidget);
    // 移动网络两项已迁到「播放与音质」，不在这个板块里。
    expect(find.byKey(const ValueKey<String>('settings-cellular-saver')), findsNothing);

    await tester.ensureVisible(pause);
    await tester.pumpAndSettle();
    await tester.tap(find.text('暂停记录听歌历史'));
    await tester.pumpAndSettle();
    expect(state.pauseListeningHistory, isTrue);
    // 不要 await player.dispose()。
  });
}

class _FakeNetworkBackend implements NetworkTypeBackend {
  const _FakeNetworkBackend(this.transport);

  final NetworkTransport transport;

  @override
  Future<NetworkTransport> current() async => transport;
}
