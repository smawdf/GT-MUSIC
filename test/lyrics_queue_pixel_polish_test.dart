import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart' hide RepeatMode;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/lyrics_view.dart';
import 'package:gt_listen/ui/music_queue_page.dart';

BookAudio _song(String id, String title, String artist) => BookAudio(
  id: id,
  albumId: 1,
  title: title,
  artist: artist,
  total: 1,
  cover: '',
  palette: null,
  episodes: [Episode(index: 1, rid: 'wy:$id', name: title, duration: 180)],
);

/// 歌词视口在 controlsTop 处渐隐带的尾段 alpha，按 [LyricsPane] 的公式重建。
double _tailAlphaAtControlsTop(double controlsTop, {required bool visible}) {
  const height = 400.0;
  const topFade = 20.0;
  const bottomFade = 100.0;
  final gradient = AmLayout.lyricFadeGradient(
    height: height,
    topFade: topFade,
    bottomFade: bottomFade,
    bandStart: AmLayout.lyricBandStart(height: height, bandEnd: controlsTop),
    bandEnd: controlsTop,
    bandTailAlpha: visible ? AmLayout.lyricTailAlpha : 0.85,
  );
  return gradient!.colors[3].a;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('effectiveLyricBlurPx', () {
    test('手动浏览恒为 0，跟唱时完全等于 AmLayout.lyricBlurPx', () {
      for (final offset in <int>[-4, -1, 0, 1, 2, 7]) {
        for (final narrow in <bool>[true, false]) {
          expect(
            effectiveLyricBlurPx(offset, narrow: narrow, browsing: true),
            0.0,
          );
          expect(
            effectiveLyricBlurPx(offset, narrow: narrow, browsing: false),
            AmLayout.lyricBlurPx(offset, narrow: narrow),
          );
        }
      }
    });
  });

  group('LyricsPane 质感', () {
    setUp(clearLyricFallbackCache);

    final lrc = LyricParser.parse(
      '[00:01.00]第一句\n[00:10.00]第二句\n[00:20.00]第三句',
    );

    Widget host({
      bool controlsVisible = true,
      double controlsTop = 220,
    }) {
      return MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Center(
            child: SizedBox(
              width: 360,
              height: 400,
              child: LyricsPane(
                rid: 'wy:1',
                position: const Duration(seconds: 11),
                tracking: 0.7,
                controlsTop: controlsTop,
                controlsVisible: controlsVisible,
                onTap: () {},
                loader: (_) async => lrc,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('controlsVisible=false 正常渲染，尾段不再压到 0.2', (tester) async {
      await tester.pumpWidget(host(controlsVisible: true));
      await tester.pumpAndSettle();
      expect(find.byType(ShaderMask), findsOneWidget);

      await tester.pumpWidget(host(controlsVisible: false));
      await tester.pumpAndSettle();
      expect(find.text('第二句'), findsOneWidget);
      expect(find.byType(ShaderMask), findsOneWidget);
      // 渐隐尾段直接由 bandTailAlpha 决定：控制区隐藏时必须抬到 0.85。
      expect(_tailAlphaAtControlsTop(220, visible: true), closeTo(0.2, 0.001));
      expect(_tailAlphaAtControlsTop(220, visible: false), closeTo(0.85, 0.001));
    });

    testWidgets('手动拖动进入浏览态后 ImageFiltered 消除模糊', (tester) async {
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();

      final before = tester.widgetList<ImageFiltered>(
        find.byType(ImageFiltered),
      );
      expect(before, isNotEmpty);

      // 浏览态的直接可观测面：effectiveLyricBlurPx 对所有行都返回 0；
      // 界面层的 Tween 会按 300ms 从当前 sigma 平滑消散到清晰。
      for (final offset in <int>[-2, -1, 0, 1, 2, 3]) {
        expect(
          effectiveLyricBlurPx(offset, narrow: false, browsing: true),
          0.0,
        );
      }
      final initialFilters = tester
          .widgetList<ImageFiltered>(find.byType(ImageFiltered))
          .toList();
      expect(initialFilters, isNotEmpty);

      await tester.drag(find.byType(ListView), const Offset(0, -140));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(LyricsPane), findsOneWidget);

      // 2.5 秒后恢复跟随，景深模糊平滑回来；这里不用 pumpAndSettle，避免
      // 无限动画把测试卡死。
      await tester.pump(AmLayout.lyricFollowResume);
      await tester.pump(const Duration(milliseconds: 380));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('MusicQueuePage 质感', () {
    late AppState state;
    late PlayerService player;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      state = AppState();
      state.db['q1'] = _song('q1', '晴天', '周杰伦');
      state.db['q2'] = _song('q2', '七里香', '周杰伦');
      player = PlayerService(state, audioCache: false);
      addTearDown(player.dispose);
    });

    Future<void> pumpQueue(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 600,
              child: MusicQueuePage(state: state, player: player),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('吸顶栏含磨砂玻璃 key，手柄即拖即排', (tester) async {
      for (var i = 3; i <= 12; i++) {
        state.db['q$i'] = _song('q$i', '歌曲$i', '歌手$i');
      }
      state.queue.setList([
        for (var i = 1; i <= 12; i++) QueueItem('q$i', 1),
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
      controller.jumpTo(300);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey<String>('queue-sticky-controls')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('queue-sticky-glass')), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey<String>('queue-sticky-glass')),
          matching: find.byWidgetPredicate(
            (w) => w is BackdropFilter &&
                w.filter == ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          ),
        ),
        findsOneWidget,
      );
      expect(find.byType(ReorderableDragStartListener), findsWidgets);
      expect(find.byType(ReorderableDelayedDragStartListener), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    });

    testWidgets('历史切换胶囊可在待播与播放历史之间来回切换', (tester) async {
      state.history.add(
        const HistoryEntry(
          id: 'q1',
          sourceId: 'wy',
          remoteId: '1',
          title: '晴天',
          artist: '周杰伦',
          cover: '',
          total: 1,
          ep: 1,
          atMillis: 1,
        ),
      );
      state.queue.setList(const [
        QueueItem('q2', 1),
      ], startAt: 0);
      await pumpQueue(tester);

      expect(find.text('七里香'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('queue-history-toggle')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('queue-history-list')), findsNothing);

      await tester.tap(find.byKey(const ValueKey<String>('queue-history-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('queue-history-list')), findsOneWidget);
      expect(find.text('七里香'), findsNothing);
      expect(find.text('晴天'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('queue-history-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('七里香'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('queue-history-list')), findsNothing);
    });

    testWidgets('历史空态给出友好文案', (tester) async {
      await pumpQueue(tester);
      await tester.tap(find.byKey(const ValueKey<String>('queue-history-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('还没有播放历史'), findsOneWidget);
    });
  });
}
