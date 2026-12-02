import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/custom_playlist_page.dart';
import 'package:gt_listen/ui/ios/swipe_track_row.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 全站曲目行 Apple Music 手势：阈值 / 触感 / 回弹 / 动作优先级，
/// 以及歌单页与自建歌单页的真实接入闭环。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget host({
    required Widget child,
    Size size = const Size(390, 844),
    bool dark = true,
  }) {
    return MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: child,
        ),
      ),
      theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
    );
  }

  Widget row({
    required Widget child,
    VoidCallback? onPlayNext,
    VoidCallback? onPlayLast,
    VoidCallback? onToggleFavorite,
    VoidCallback? onRemove,
    bool isFavorite = false,
    bool enabled = true,
    double borderRadius = 0,
  }) {
    return AppleSwipeTrackRow(
      onPlayNext: onPlayNext,
      onPlayLast: onPlayLast,
      onToggleFavorite: onToggleFavorite,
      onRemove: onRemove,
      isFavorite: isFavorite,
      enabled: enabled,
      borderRadius: borderRadius,
      child: SizedBox(height: 64, child: child),
    );
  }

  /// 用 pointer 事件精确控制位移：GestureDetector 收到的是逐帧 delta，
  /// 普通 tester.drag 在单测里会按固定步长拆分，跨阈值时不易精确断言。
  Future<void> swipe(
    WidgetTester tester,
    Finder finder,
    double dx, {
    double yOffset = 0,
  }) async {
    final center = tester.getCenter(finder) + Offset(0, yOffset);
    final gesture = await tester.startGesture(center);
    final steps = (dx.abs() / 16).ceil().clamp(1, 24);
    for (var i = 1; i <= steps; i++) {
      await gesture.moveTo(center + Offset(dx * i / steps, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    // 松手动作同步触发；回弹动画 220ms，多走几帧确认归零。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('阈值常量', () {
    test('三档阈值与 Apple Music 规格一致', () {
      expect(kSwipeActionThreshold, 56.0);
      expect(kSwipeDeepThreshold, 128.0);
      expect(kSwipeMaxExtent, 168.0);
    });
  });

  group('AppleSwipeTrackRow 原语', () {
    testWidgets('右滑浅拉触发下一首播放，行弹性归零', (tester) async {
      var next = 0;
      var last = 0;
      await tester.pumpWidget(
        host(
          child: row(
            onPlayNext: () => next++,
            onPlayLast: () => last++,
            child: const Text('浅拉'),
          ),
        ),
      );

      await swipe(tester, find.text('浅拉'), kSwipeActionThreshold + 8);
      expect(next, 1);
      expect(last, 0);

      final transform = tester.widget<Transform>(
        find.byKey(const ValueKey<String>('apple-swipe-content')),
      );
      // Matrix4 的平移分量存在 e[12]/e[13]；归零即两轴都是 0。
      expect(transform.transform.entry(3, 0), 0);
      expect(transform.transform.entry(3, 1), 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('右滑深拉只触发最后播放，不触发下一首', (tester) async {
      var next = 0;
      var last = 0;
      await tester.pumpWidget(
        host(
          child: row(
            onPlayNext: () => next++,
            onPlayLast: () => last++,
            child: const Text('深拉'),
          ),
        ),
      );

      await swipe(tester, find.text('深拉'), kSwipeDeepThreshold + 20);
      expect(last, 1);
      expect(next, 0);
    });

    testWidgets('没有 onPlayLast 时深拉仍触发下一首播放', (tester) async {
      var next = 0;
      await tester.pumpWidget(
        host(
          child: row(
            onPlayNext: () => next++,
            child: const Text('单档右滑'),
          ),
        ),
      );

      await swipe(tester, find.text('单档右滑'), kSwipeDeepThreshold + 40);
      expect(next, 1);
    });

    testWidgets('左滑触发收藏；有 onRemove 时优先移除', (tester) async {
      var fav = 0;
      var removed = 0;
      await tester.pumpWidget(
        host(
          child: row(
            onToggleFavorite: () => fav++,
            child: const Text('收藏'),
          ),
        ),
      );
      await swipe(tester, find.text('收藏'), -(kSwipeActionThreshold + 8));
      expect(fav, 1);

      await tester.pumpWidget(
        host(
          child: row(
            onToggleFavorite: () => fav++,
            onRemove: () => removed++,
            child: const Text('移除'),
          ),
        ),
      );
      await swipe(tester, find.text('移除'), -(kSwipeActionThreshold + 8));
      expect(removed, 1);
      expect(fav, 1);
    });

    testWidgets('enabled: false 时左右滑动都不触发任何回调', (tester) async {
      var next = 0;
      var fav = 0;
      await tester.pumpWidget(
        host(
          child: row(
            onPlayNext: () => next++,
            onToggleFavorite: () => fav++,
            enabled: false,
            child: const Text('禁用'),
          ),
        ),
      );

      await swipe(tester, find.text('禁用'), kSwipeDeepThreshold + 30);
      await swipe(tester, find.text('禁用'), -(kSwipeDeepThreshold + 30));
      expect(next, 0);
      expect(fav, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('360dp 窄屏滑到最大位移零 RenderFlex 溢出', (tester) async {
      final size = tester.view.physicalSize;
      final ratio = tester.view.devicePixelRatio;
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = ratio;
      });

      await tester.pumpWidget(
        host(
          size: const Size(360, 640),
          child: row(
            onPlayNext: () {},
            onPlayLast: () {},
            onToggleFavorite: () {},
            borderRadius: 10,
            child: const Text('窄屏测试行'),
          ),
        ),
      );

      // 拉到远超 maxExtent，阻尼后的实际位移仍受控，面板文字不溢出。
      await swipe(tester, find.text('窄屏测试行'), kSwipeMaxExtent + 120);
      await swipe(tester, find.text('窄屏测试行'), -(kSwipeMaxExtent + 120));
      expect(tester.takeException(), isNull);
    });

    testWidgets('无对应方向回调时该方向不跟手', (tester) async {
      int? captured;
      await tester.pumpWidget(
        host(
          child: row(
            onPlayNext: () => captured = 1,
            child: const Text('只右滑'),
          ),
        ),
      );

      await swipe(tester, find.text('只右滑'), -80);
      expect(captured, isNull);
    });
  });

  group('页面接入', () {
    const playlist = MusicPlaylist(id: 9, name: '深夜书房', trackCount: 1);
    const songs = <MusicSong>[
      MusicSong(id: 1, name: '漠河舞厅', artist: '柳爽', seconds: 221),
    ];

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      CustomPlaylistStore.resetForTest();
      final view = TestWidgetsFlutterBinding.ensureInitialized()
          .platformDispatcher
          .views
          .first;
      view.physicalSize = const Size(900, 2000);
      view.devicePixelRatio = 1.0;
      addTearDown(view.reset);
    });

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('MusicPlaylistPage 右滑浅拉把歌插到队列下一首', (tester) async {
      final state = AppState();
      await tester.pumpWidget(
        MaterialApp(
          home: ModeScope(
            controller: ModeController(),
            child: MusicPlaylistPage(
              playlist: playlist,
              state: state,
              onOpenBook: (_) async {},
              onClose: () {},
              fetcher: (_) async => songs,
            ),
          ),
        ),
      );
      await settle(tester);

      await swipe(
        tester,
        find.byKey(const ValueKey<String>('apple-swipe-row-playlist-1')),
        kSwipeActionThreshold + 32,
      );

      expect(state.queue.length, 1);
      expect(state.queue.current?.bookId, 'w1');
      expect(state.book('w1'), isNotNull);
      // toast 的 2100ms 定时器必须排空。
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('MusicPlaylistPage 左滑切换收藏状态', (tester) async {
      final state = AppState();
      await tester.pumpWidget(
        MaterialApp(
          home: ModeScope(
            controller: ModeController(),
            child: MusicPlaylistPage(
              playlist: playlist,
              state: state,
              onOpenBook: (_) async {},
              onClose: () {},
              fetcher: (_) async => songs,
            ),
          ),
        ),
      );
      await settle(tester);

      expect(state.isFaved('w1'), isFalse);
      await swipe(
        tester,
        find.byKey(const ValueKey<String>('apple-swipe-row-playlist-1')),
        -(kSwipeActionThreshold + 32),
      );
      expect(state.isFaved('w1'), isTrue);

      await swipe(
        tester,
        find.byKey(const ValueKey<String>('apple-swipe-row-playlist-1')),
        -(kSwipeActionThreshold + 32),
      );
      expect(state.isFaved('w1'), isFalse);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('CustomPlaylistPage 非编辑态左滑移除曲目', (tester) async {
      final state = AppState();
      const song = MusicSong(
        id: 2,
        name: '晴天',
        artist: '周杰伦',
        seconds: 269,
        rid: 'wy:2',
      );
      final pl = await CustomPlaylistStore.create(
        '滑动移除',
        initialSongs: const <MusicSong>[song],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: CustomPlaylistPage(
            playlistId: pl.id,
            state: state,
            onOpenBook: (_) async {},
          ),
        ),
      );
      await settle(tester);

      expect(find.text('晴天'), findsOneWidget);
      await swipe(
        tester,
        find.byKey(const ValueKey<String>('apple-swipe-row-custom-wy:2')),
        -(kSwipeActionThreshold + 32),
      );
      await settle(tester);

      final after = await CustomPlaylistStore.byId(pl.id);
      expect(after!.trackCount, 0);
      expect(find.text('晴天'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
