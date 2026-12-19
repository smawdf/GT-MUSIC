import 'package:flutter/services.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart' show CacheUsage;
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    toastMsg.value = '';
  });

  testWidgets('恢复默认设置保留队列内容并复位播放模式', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = AppState();
    final player = PlayerService(state);
    final item = const QueueItem('wy:1', 1);
    state.queue
      ..setList(<QueueItem>[item], startAt: 0)
      ..setRepeat(RepeatMode.one)
      ..setShuffle(true)
      ..setAutoPlay(true);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsView(
            state: state,
            palette: CoverPalette.fallback,
            player: player,
            themeController: ThemeController(),
            loadCacheUsage: () async => const CacheUsage(0, 0),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('数据与隐私'));
    await tester.pumpAndSettle();

    final resetRow = find.byKey(const ValueKey<String>('data-reset-defaults'));
    await tester.tap(find.descendant(of: resetRow, matching: find.text('恢复')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();

    expect(state.queue.repeat, RepeatMode.all);
    expect(state.queue.shuffle, isFalse);
    expect(state.queue.autoPlay, isFalse);
    expect(state.queue.items, <QueueItem>[item]);
    expect(state.queue.index, 0);
    expect(toastMsg.value, '已恢复默认设置');
    await tester.pump(const Duration(seconds: 3));
    expect(toastMsg.value, isEmpty);
  });

  testWidgets('剪贴板读取失败后允许重试', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = AppState();
    final player = PlayerService(state);
    final platform = tester.binding.defaultBinaryMessenger;
    var denied = true;
    platform.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        if (denied) throw PlatformException(code: 'denied');
        return {
          'text': '{"app":"gt_listen","version":1,"prefs":{"pref.speed":1.5}}',
        };
      }
      return null;
    });
    addTearDown(
      () => platform.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsView(
            state: state,
            palette: CoverPalette.fallback,
            player: player,
            themeController: ThemeController(),
            loadCacheUsage: () async => const CacheUsage(0, 0),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('数据与隐私'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('粘贴'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(toastMsg.value, contains('剪贴板'));
    expect(state.speed, 1.0);
    expect(find.text('粘贴'), findsOneWidget);
    denied = false;
    await tester.tap(find.text('粘贴'));
    await tester.pumpAndSettle();
    expect(state.speed, 1.5);
    await tester.pump(const Duration(seconds: 3));
  });
}
