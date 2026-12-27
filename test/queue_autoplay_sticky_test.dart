// Task 6：队列 AutoPlay（∞ 无限播放）+ 吸顶控制头 —— 专项验收。
//
// 覆盖：PlayQueue.autoPlay / appendItems、PlayerService 持久化与自动续播链路、
// 三颗模式胶囊、吸顶控制条与 onHeaderOffsetChanged 互不破坏。

import 'dart:convert';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
// The platform API is transitive through just_audio and used only by this test.
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/music_queue_page.dart';

import 'player_service_test.dart' show FakeJustAudioPlatform;

BookAudio song(String id, String title, String artist) => BookAudio(
  id: id,
  albumId: id.hashCode & 0x7fffffff,
  title: title,
  artist: artist,
  total: 1,
  cover: '',
  palette: null,
  episodes: [
    Episode(index: 1, rid: 'wy:$id', name: title, duration: 180),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    JustAudioPlatform.instance = FakeJustAudioPlatform();
  });

  // ── 1. PlayQueue 状态与 appendItems ───────────────────────────────────
  group('PlayQueue.autoPlay / appendItems', () {
    test('autoPlay 默认 false，toggle/set 通知且无变化不通知', () {
      final q = PlayQueue();
      expect(q.autoPlay, isFalse);
      var notifications = 0;
      q.addListener(() => notifications++);

      q.setAutoPlay(false);
      expect(notifications, 0);

      q.setAutoPlay(true);
      expect(q.autoPlay, isTrue);
      expect(notifications, 1);

      q.toggleAutoPlay();
      expect(q.autoPlay, isFalse);
      expect(notifications, 2);
    });

    test('appendItems 顺序模式：追加到队尾且保持当前项', () {
      final q = PlayQueue()
        ..setList(const [
          QueueItem('a', 1),
          QueueItem('b', 1),
          QueueItem('c', 1),
        ], startAt: 1);
      q.appendItems(const [QueueItem('x', 1), QueueItem('y', 1)]);
      expect(q.items.map((e) => e.bookId).toList(), [
        'a',
        'b',
        'c',
        'x',
        'y',
      ]);
      expect(q.current, const QueueItem('b', 1));
      expect(q.index, 1);
      expect(q.peekNext(), const QueueItem('c', 1));
    });

    test('appendItems 随机模式：新下标追加到 _order 末尾，已播/当前顺序不变', () {
      final q = PlayQueue()
        ..setList(const [
          QueueItem('a', 1),
          QueueItem('b', 1),
          QueueItem('c', 1),
        ], startAt: 1, shuffle: true);
      final before = q.playOrder.toList();
      expect(before.first, const QueueItem('b', 1));

      q.appendItems(const [QueueItem('x', 1), QueueItem('y', 1)]);

      final after = q.playOrder;
      expect(after.first, before.first);
      expect(after.sublist(0, before.length), before);
      expect(after.sublist(before.length).map((e) => e.bookId).toList(), [
        'x',
        'y',
      ]);
      expect(q.current, const QueueItem('b', 1));
    });

    test('appendItems 清掉 trimmedBookId 并通知', () {
      final q = PlayQueue()
        ..setList(const [QueueItem('a', 1), QueueItem('b', 1)])
        ..clearUpcoming();
      expect(q.trimmedBookId, 'a');
      var notifications = 0;
      q.addListener(() => notifications++);
      q.appendItems(const [QueueItem('x', 1)]);
      expect(q.trimmedBookId, isNull);
      expect(notifications, 1);
    });
  });

  // ── 2. 持久化（含老 JSON 向后兼容）────────────────────────────────────
  group('PlayerService.autoPlay 持久化', () {
    test('开启的 autoPlay 写入并恢复', () async {
      final state = AppState();
      final player = PlayerService(state, audioCache: false);
      addTearDown(player.dispose);

      state.queue.setAutoPlay(true);
      await player.restoreMode();

      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(prefs.getString('set.queueMode')!);
      expect(raw['autoPlay'], isTrue);

      final restored = AppState();
      final next = PlayerService(restored, audioCache: false);
      addTearDown(next.dispose);
      await next.restoreMode();
      expect(restored.queue.autoPlay, isTrue);
    });

    test('老 JSON 无 autoPlay 字段时默认 false', () async {
      SharedPreferences.setMockInitialValues({
        'set.queueMode': jsonEncode({'repeat': 'all', 'shuffle': false}),
      });
      final state = AppState();
      final player = PlayerService(state, audioCache: false);
      addTearDown(player.dispose);
      await player.restoreMode();
      expect(state.queue.autoPlay, isFalse);
    });
  });

  // ── 3. 自动续播链路 ───────────────────────────────────────────────────
  group('autoPlay 自动补充并续播', () {
    PlayerService serviceWith(AppState state) {
      final service = PlayerService(state, audioCache: false);
      addTearDown(service.dispose);
      return service;
    }

    test('播到队尾且 autoPlay=true：注入 fetcher 自动补货并切到第一首新歌', () async {
      final state = AppState();
      state.db['s1'] = song('s1', '晴天', '周杰伦');
      state.db['s2'] = song('s2', '七里香', '周杰伦');
      state.setBook('s1');
      state.db['s2'] = song('s2', '七里香', '周杰伦');
      state.queue.setList(const [
        QueueItem('s1', 1),
        QueueItem('s2', 1),
      ], startAt: 1, repeat: RepeatMode.off);
      state.queue.setAutoPlay(true);

      final player = serviceWith(state);
      player.isMusic = () => true;

      var fetchCount = 0;
      player.autoPlayFetcher = (current) async {
        fetchCount++;
        return [
          MusicSong(id: 9, name: '稻香', artist: '周杰伦', rid: 'wy:9'),
          MusicSong(id: 10, name: '夜曲', artist: '周杰伦', rid: 'wy:10'),
        ];
      };

      await player.next(auto: true);

      expect(fetchCount, 1);
      expect(state.queue.length, greaterThan(3));
      // musicBook() 给网歌曲 id 加平台前缀（w9 / w10），这里只验证新条目入队。
      final ids = state.queue.items.map((e) => e.bookId).toList();
      expect(ids.any((id) => id != 's1' && id != 's2'), isTrue);
      expect(state.bookId, isNot('s2'));
      expect(state.queue.autoPlay, isTrue);
    });

    test('autoPlay=false：到队尾不触发 fetcher', () async {
      final state = AppState();
      state.db['s1'] = song('s1', '晴天', '周杰伦');
      state.db['s2'] = song('s2', '七里香', '周杰伦');
      state.setBook('s2');
      state.queue.setList(const [
        QueueItem('s1', 1),
        QueueItem('s2', 1),
      ], startAt: 1, repeat: RepeatMode.off);
      state.queue.setAutoPlay(false);

      final player = serviceWith(state);
      player.isMusic = () => true;

      var fetchCount = 0;
      player.autoPlayFetcher = (current) async {
        fetchCount++;
        return [MusicSong(id: 9, name: '稻香', artist: '周杰伦', rid: 'wy:9')];
      };

      await player.next(auto: true);
      expect(fetchCount, 0);
      expect(state.queue.length, 2);
    });
  });

  // ── 4. 三颗模式胶囊 + 尾部提示 ────────────────────────────────────────
  testWidgets('三颗模式胶囊、autoPlay 切换与尾部提示', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    state.db['s1'] = song('s1', '晴天', '周杰伦');
    state.db['s2'] = song('s2', '七里香', '周杰伦');
    state.queue.setList(const [
      QueueItem('s1', 1),
      QueueItem('s2', 1),
    ], startAt: 0);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 650,
            child: MusicQueuePage(state: state),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 三颗胶囊都在：随机 / 循环 / 无限播放。
    expect(find.byIcon(AppIcons.shuffle), findsOneWidget);
    expect(find.byIcon(AppIcons.repeat), findsOneWidget);
    expect(find.byIcon(AppIcons.infinity), findsOneWidget);
    final autoplayBtn = find.byKey(const ValueKey<String>('queue-autoplay-btn'));
    expect(autoplayBtn, findsOneWidget);
    expect(state.queue.autoPlay, isFalse);
    expect(find.text('无限播放已开启 · 播完自动续播相似歌曲'), findsNothing);

    await tester.tap(autoplayBtn);
    await tester.pumpAndSettle();
    expect(state.queue.autoPlay, isTrue);
    expect(find.text('无限播放已开启 · 播完自动续播相似歌曲'), findsOneWidget);
  });

  // ── 5. 吸顶控制条 + offset 回调 ───────────────────────────────────────
  testWidgets('长队列上滑后吸顶控制条出现、可点击、offset 回调准确', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    for (var i = 1; i <= 20; i++) {
      state.db['s$i'] = song('s$i', '歌曲$i', '歌手$i');
    }
    state.queue.setList([
      for (var i = 1; i <= 20; i++) QueueItem('s$i', 1),
    ], startAt: 0);

    final controller = ScrollController();
    final offsets = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 500,
            child: MusicQueuePage(
              state: state,
              scrollController: controller,
              onHeaderOffsetChanged: offsets.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 初始未吸顶，offset 回调为 0（无历史区）。
    expect(find.byKey(const ValueKey<String>('queue-sticky-controls')), findsNothing);
    expect(offsets.isNotEmpty, isTrue);
    expect(offsets.first, 0.0);

    // 上滑超过控制排高度：吸顶条出现。
    controller.jumpTo(300.0);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('queue-sticky-controls')), findsOneWidget);
    expect(offsets.last, closeTo(-300.0, 0.5));

    // 吸顶条里的三颗按钮仍可点击。
    final sticky = find.byKey(const ValueKey<String>('queue-sticky-controls'));
    expect(
      find.descendant(of: sticky, matching: find.byKey(
        const ValueKey<String>('queue-autoplay-btn'),
      )),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: sticky, matching: find.byKey(
        const ValueKey<String>('queue-autoplay-btn'),
      )),
    );
    await tester.pumpAndSettle();
    expect(state.queue.autoPlay, isTrue);

    expect(
      find.descendant(of: sticky, matching: find.byIcon(AppIcons.shuffle)),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: sticky, matching: find.byIcon(AppIcons.shuffle)),
    );
    await tester.pumpAndSettle();
    expect(state.queue.shuffle, isTrue);

    // 滚回顶部：吸顶条收起，offset 回到 0。
    controller.jumpTo(0.0);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('queue-sticky-controls')), findsNothing);
    expect(offsets.last, closeTo(0.0, 0.5));

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('当前曲头部离开顶栏后才显示吸顶玻璃', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    for (var i = 1; i <= 20; i++) {
      state.db['s$i'] = song('s$i', '歌曲$i', '歌手$i');
    }
    state.queue.setList([
      for (var i = 1; i <= 20; i++) QueueItem('s$i', 1),
    ], startAt: 0);

    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 500,
            child: MusicQueuePage(state: state, scrollController: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    const headerEnd = AmLayout.lyricHeaderSize + 16;
    controller.jumpTo(headerEnd - 1);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('queue-sticky-controls')),
      findsNothing,
    );

    controller.jumpTo(headerEnd);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('queue-sticky-controls')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('吸顶后绝不重复渲染控制排/标题行，交接零跳动且首条待播不与吸顶重叠', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    for (var i = 1; i <= 20; i++) {
      state.db['s$i'] = song('s$i', '歌曲$i', '歌手$i');
    }
    state.queue.setList([
      for (var i = 1; i <= 20; i++) QueueItem('s$i', 1),
    ], startAt: 0);

    final controller = ScrollController();
    QueueItem? tappedItem;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 500,
            child: MusicQueuePage(
              state: state,
              scrollController: controller,
              onPlayItem: (item) => tappedItem = item,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    const headerEnd = AmLayout.lyricHeaderSize + 16;
    controller.jumpTo(headerEnd - 1);
    await tester.pumpAndSettle();
    final beforePillTop = tester
        .getTopLeft(find.byKey(const ValueKey<String>('queue-autoplay-btn')))
        .dy;
    final beforeTitleTop = tester.getTopLeft(find.text('即将播放 · 19 首')).dy;

    // 跨越吸顶边界：唯一一份控制排与标题行，纵向位置 0 跳动。
    controller.jumpTo(headerEnd);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('queue-autoplay-btn')),
      findsOneWidget,
    );
    expect(find.text('即将播放 · 19 首'), findsOneWidget);
    expect(find.text('清空待播'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('queue-history-toggle')),
      findsOneWidget,
    );

    final stickyRect = tester.getRect(
      find.byKey(const ValueKey<String>('queue-sticky-controls')),
    );
    final afterPillTop = tester
        .getTopLeft(find.byKey(const ValueKey<String>('queue-autoplay-btn')))
        .dy;
    final afterTitleTop = tester.getTopLeft(find.text('即将播放 · 19 首')).dy;
    expect((afterPillTop - beforePillTop).abs(), lessThanOrEqualTo(1.5));
    expect((afterTitleTop - beforeTitleTop).abs(), lessThanOrEqualTo(1.5));

    // 首条待播曲目紧贴吸顶条下方，绝不压在「即将播放」文字上。
    final firstSongTop = tester.getTopLeft(find.text('歌曲2')).dy;
    expect(firstSongTop, greaterThanOrEqualTo(stickyRect.bottom - 0.5));

    // 继续上滚 52dp 让「歌曲2」滑入吸顶条背后：仍然只有唯一一份标题行，
    // 且点在吸顶「即将播放」文案上不会穿透误触背后的「歌曲2」。
    controller.jumpTo(headerEnd + 52);
    await tester.pumpAndSettle();
    expect(find.text('即将播放 · 19 首'), findsOneWidget);
    expect(find.text('清空待播'), findsOneWidget);
    await tester.tap(find.text('即将播放 · 19 首'));
    await tester.pumpAndSettle();
    expect(tappedItem, isNull, reason: '点吸顶标题不能穿透触发背后曲目切歌');

    // 从吸顶态切到「历史」再切回「待播」：吸顶态随偏移归零同步收起，不再错位压顶。
    await tester.tap(find.byKey(const ValueKey<String>('queue-history-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('播放历史'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('queue-history-toggle')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('queue-sticky-controls')),
      findsNothing,
    );
    expect(find.text('即将播放 · 19 首'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('带水平与顶部内边距（横屏队列）跨吸顶阈值时横向与纵向均零跳动', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    for (var i = 1; i <= 20; i++) {
      state.db['s$i'] = song('s$i', '歌曲$i', '歌手$i');
    }
    state.queue.setList([
      for (var i = 1; i <= 20; i++) QueueItem('s$i', 1),
    ], startAt: 0);

    final controller = ScrollController();
    const pad = EdgeInsets.fromLTRB(4, 8, 8, 24);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 500,
            child: MusicQueuePage(
              state: state,
              scrollController: controller,
              padding: pad,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final threshold = pad.top + AmLayout.lyricHeaderSize + 16;
    controller.jumpTo(threshold - 1);
    await tester.pumpAndSettle();
    final beforeRect = tester.getRect(
      find.byKey(const ValueKey<String>('queue-autoplay-btn')),
    );

    controller.jumpTo(threshold);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('queue-sticky-controls')),
      findsOneWidget,
    );
    final afterRect = tester.getRect(
      find.byKey(const ValueKey<String>('queue-autoplay-btn')),
    );
    expect((afterRect.left - beforeRect.left).abs(), lessThanOrEqualTo(0.5));
    expect((afterRect.right - beforeRect.right).abs(), lessThanOrEqualTo(0.5));
    expect((afterRect.top - beforeRect.top).abs(), lessThanOrEqualTo(1.5));

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  // 仅用于让 AmLayout 的 import 被分析器认为已使用（阈值断言需要它）。
  test('control row threshold uses AmLayout', () {
    expect(AmLayout.lyricHeaderSize, 68);
  });
}
