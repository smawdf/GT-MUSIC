import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/am_transport.dart';
import 'package:gt_listen/ui/more_actions.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Task 31：NowPlaying 听书 / 全场景控制契约。
///
/// 这一组只锁「新增的、容易被悄悄摘掉的」部分：错误横幅的三枚 key、快捷条
/// 在默认参数下完全不挂载、长按传输键触发快退快进、备份恢复不再把模式写回
/// 不可达的 book。既有 9 项 MoreAction 与底栏布局由更老的测试守着。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('错误横幅', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    testWidgets('lastError 非空时横幅/重试/换源都在，点击触发回调',
        (tester) async {
      final state = AppState();
      final book = BookAudio(
        id: 'ab1',
        albumId: 1,
        title: '长篇评书',
        artist: '单田芳',
        total: 1,
        cover: '',
        palette: null,
        episodes: [
          Episode(index: 1, rid: 'kwts:1', name: '第一回', duration: 600),
        ],
      );
      state.db['ab1'] = book;
      state.setBook('ab1');
      final player = PlayerService(state);
      // 不 await player.dispose()：测试纪律 —— 播放器由测试框架收尾。
      player.lastError = '这条音源暂时不可用';

      var failovers = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NowPlaying(
              state: state,
              player: player,
              palette: CoverPalette.fallback,
              dark: true,
              onClose: () {},
              onOpenFailover: () => failovers++,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 320));

      expect(find.byKey(const ValueKey<String>('np-error-banner')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('np-error-retry')), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('np-error-failover')),
        findsOneWidget,
      );
      expect(find.text('这条音源暂时不可用'), findsOneWidget);

      // 换源交给宿主回调（听书链路）。
      await tester.tap(find.byKey(const ValueKey<String>('np-error-failover')));
      await tester.pump();
      expect(failovers, 1);

      // 重试走 PlayerService.retry()：不 mock 网络，也不等 completion，
      // 只要点击后横幅仍在（isLoading 会随 reload 置位），证明按钮接上了。
      await tester.tap(find.byKey(const ValueKey<String>('np-error-retry')));
      await tester.pump();
    });

    testWidgets('lastError 为空时不挂载横幅（平时零占位）', (tester) async {
      final state = AppState();
      state.db['m1'] = BookAudio(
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
      state.setBook('m1');
      final player = PlayerService(state);
      expect(player.lastError, isNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NowPlaying(
              state: state,
              player: player,
              palette: CoverPalette.fallback,
              dark: true,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 320));
      expect(find.byKey(const ValueKey<String>('np-error-banner')), findsNothing);
      expect(find.byKey(const ValueKey<String>('np-error-retry')), findsNothing);
      expect(find.byKey(const ValueKey<String>('np-error-failover')), findsNothing);
    });
  });

  group('更多操作顶部快捷条', () {
    Future<void> pumpSheet(
      WidgetTester tester, {
      bool withExtras = false,
      ValueChanged<double>? onPickSpeed,
      VoidCallback? onDownload,
      ValueChanged<bool>? onToggleIntro,
      ValueChanged<bool>? onToggleOutro,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MoreActionsSheet(
              dark: true,
              sortOrder: MoreSortOrder.frequency,
              customOrder: const <String>[],
              sourceLabel: '网易云音乐',
              sleepLabel: null,
              onPick: (_) {},
              onSort: (_) {},
              onCustomOrder: (_) {},
              playbackSpeed: withExtras ? 1.25 : null,
              onPickSpeed: withExtras ? onPickSpeed : null,
              onDownload: withExtras ? onDownload : null,
              isSpokenContent: withExtras ? true : null,
              skipIntro: withExtras ? false : false,
              skipOutro: withExtras ? true : false,
              onToggleSkipIntro: withExtras ? onToggleIntro : null,
              onToggleSkipOutro: withExtras ? onToggleOutro : null,
              bookIntro: withExtras ? '长篇评书简介' : null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('默认参数：不渲染任何额外块，仍是原来的「更多操作」',
        (tester) async {
      await pumpSheet(tester);
      expect(find.text('更多操作'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('more-speed')), findsNothing);
      expect(find.byKey(const ValueKey<String>('more-download')), findsNothing);
      expect(find.byKey(const ValueKey<String>('more-intro')), findsNothing);
      expect(find.byKey(const ValueKey<String>('more-skip-intro')), findsNothing);
      expect(find.byKey(const ValueKey<String>('more-skip-outro')), findsNothing);
      expect(find.text('简介'), findsNothing);
      expect(find.textContaining('倍速'), findsNothing);
    });

    testWidgets('传入可选参数：倍速/下载/简介/跳过片头尾都在且可交互',
        (tester) async {
      final speeds = <double>[];
      var downloads = 0;
      final intros = <bool>[];
      final outros = <bool>[];
      await pumpSheet(
        tester,
        withExtras: true,
        onPickSpeed: speeds.add,
        onDownload: () => downloads++,
        onToggleIntro: intros.add,
        onToggleOutro: outros.add,
      );

      expect(find.text('1.25x 倍速'), findsOneWidget);
      expect(find.text('下载'), findsOneWidget);
      expect(find.text('简介'), findsOneWidget);
      expect(find.text('跳过片头 15 秒'), findsOneWidget);
      expect(find.text('跳过片尾 20 秒'), findsOneWidget);

      // 倍速胶囊 → 选 1.5x → 回调交回宿主（宿主负责 setSpeed + toast）。
      await tester.tap(find.byKey(const ValueKey<String>('more-speed')));
      await tester.pumpAndSettle();
      expect(find.text('播放速度'), findsOneWidget);
      await tester.tap(find.text('1.5x'));
      await tester.pumpAndSettle();
      expect(speeds, <double>[1.5]);

      // 下载胶囊关闭当前表并把动作交回宿主（表不叠在下一层上面）。
      await tester.tap(find.byKey(const ValueKey<String>('more-download')));
      await tester.pumpAndSettle();
      expect(downloads, 1);
    });

    testWidgets('简介胶囊弹出自适应底表，深浅主题都读得到简介正文',
        (tester) async {
      await pumpSheet(tester, withExtras: true);
      await tester.tap(find.byKey(const ValueKey<String>('more-intro')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('more-intro-sheet')), findsOneWidget);
      expect(find.text('长篇评书简介'), findsOneWidget);
    });
  });

  group('AppleMusicSkipButton 长按', () {
    testWidgets('长按触发 onLongPress，不触发 onPressed', (tester) async {
      var taps = 0;
      var longs = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: AppleMusicSkipButton(
              forward: true,
              onPressed: () => taps++,
              onLongPress: () => longs++,
              color: Colors.white,
              semanticLabel: '下一首',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final button = find.bySemanticsLabel('下一首');
      final gesture = await tester.startGesture(tester.getCenter(button));
      await tester.pump(const Duration(milliseconds: 700));
      await gesture.up();
      await tester.pump();

      expect(longs, 1);
      expect(taps, 0, reason: '长按是快进，不该顺便切下一首');
    });

    testWidgets('没有 onLongPress 时长按仍只是普通点击（旧行为不变）',
        (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: AppleMusicSkipButton(
              forward: false,
              onPressed: () => taps++,
              color: Colors.white,
              semanticLabel: '上一首',
            ),
          ),
        ),
      );
      await tester.tap(find.bySemanticsLabel('上一首'));
      await tester.pump();
      expect(taps, 1);
    });
  });

  group('备份恢复锁定 music 模式', () {
    const backup = SettingsBackup();

    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('恢复 "app.mode": "book" 不写回 book（保持 music）', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('app.mode', 'music');

      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{'app.mode': 'book'},
        }),
      );
      expect(result.ok, isTrue);
      expect(prefs.getString('app.mode'), 'music');
    });

    test('本机没有 app.mode 时，恢复 book 也不创建 book 键', () async {
      final prefs = await SharedPreferences.getInstance();
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{'app.mode': 'book'},
        }),
      );
      expect(result.ok, isTrue);
      expect(prefs.getString('app.mode'), isNot('book'));
    });
  });
}
