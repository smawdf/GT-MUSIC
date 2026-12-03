import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/lyrics_view.dart';
import 'package:gt_listen/ui/mini_lyric.dart';
import 'package:gt_listen/ui/music_queue_page.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 第三批：播放页的两个「别再重建 / 别再销毁」契约（Issue #9 / #11）。
void main() {
  group('歌词 ↔ 队列的对称交错缓动', () {
    test('退场层 65% 内走完、进场层 25% 才起步：两层错峰且中间不留空', () {
      expect(queueSwap, const Duration(milliseconds: 320));
      expect(queueLyricLayerAlpha(0), 1.0);
      expect(queueLyricLayerAlpha(0.65), 0.0);
      expect(queueLyricLayerAlpha(1), 0.0);
      expect(queuePanelAlpha(0), 0.0);
      expect(queuePanelAlpha(0.25), 0.0);
      expect(queuePanelAlpha(1), 1.0);

      // 单调：一个 q 只对应一个不透明度，反复切也不会「先凸再凹」。
      var prev = 2.0;
      for (var q = 0.0; q <= 1.0; q += 0.05) {
        final v = queueLyricLayerAlpha(q);
        expect(v, lessThanOrEqualTo(prev));
        prev = v;
      }

      // 交错：中点两层同时在屏上（旧的还没退干净、新的已经起来），
      // 但合起来仍有一层在主位 —— 不是两层各半的灰。
      expect(queueLyricLayerAlpha(0.5), greaterThan(0));
      expect(queuePanelAlpha(0.5), greaterThan(0));
      expect(
        queueLyricLayerAlpha(0.5) + queuePanelAlpha(0.5),
        greaterThan(0.7),
      );
      // 42ms 死区已消除：q 一过 0.25，进场层立刻有值（以前那一段谁都不到）。
      expect(queuePanelAlpha(0.26), greaterThan(0));
    });

    test('缩放与透明度同步：歌词 1.0 → 0.96，队列 0.96 → 1.0', () {
      expect(queueLyricLayerScale(0), 1.0);
      expect(queueLyricLayerScale(1), closeTo(0.96, 1e-9));
      expect(queuePanelScale(0), closeTo(0.96, 1e-9));
      expect(queuePanelScale(1), 1.0);
      for (final q in <double>[0.2, 0.5, 0.8]) {
        expect(queueLyricLayerScale(q), lessThanOrEqualTo(1.0));
        expect(queueLyricLayerScale(q), greaterThanOrEqualTo(0.96));
        expect(queuePanelScale(q), greaterThanOrEqualTo(0.96));
        expect(queuePanelScale(q), lessThanOrEqualTo(1.0));
      }
    });
  });

  group('播放页', () {
    late AppState state;
    late PlayerService player;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      state = AppState();
      state.db['m1'] = _song('m1', '晴天', '周杰伦', 'wy:1');
      state.db['m2'] = _song('m2', '稻香', '周杰伦', 'wy:2');
      state.setBook('m1');
      player = PlayerService(state);
    });

    tearDown(() {
      player.dispose();
      state.dispose();
    });

    Future<void> pump(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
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
    }

    testWidgets('markProgress 不再整页重建：进度条自己走，页面 build 次数不涨', (tester) async {
      // 先把时长钉住：之后每次上报都只是「纯进度」，按既有契约不广播结构变化。
      state.markProgress(Duration.zero, const Duration(minutes: 4));
      NowPlayingState.debugBuildCount = 0;
      await pump(tester);
      final baseline = NowPlayingState.debugBuildCount;
      expect(baseline, greaterThan(0));
      expect(find.text(AmLayout.amPosition(Duration.zero)), findsOneWidget);

      state.markProgress(
        const Duration(seconds: 12),
        const Duration(minutes: 4),
      );
      await tester.pump();

      expect(
        NowPlayingState.debugBuildCount,
        baseline,
        reason: '进度 tick 不该重建整页 3884 行（Issue #9）',
      );
      expect(
        find.text(AmLayout.amPosition(const Duration(seconds: 12))),
        findsOneWidget,
        reason: '进度条那一格自己的 ValueListenableBuilder 要跟着走',
      );
    });

    testWidgets('歌词页吃的是共享控制器：controller / simplified / visible 全部接线', (tester) async {
      await pump(tester);
      await tester.tap(find.byIcon(AppIcons.lyrics));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      var pane = tester.widget<LyricsPane>(find.byType(LyricsPane));
      expect(pane.controller, same(state.activeLyrics), reason: '与播放条 100% 同源');
      expect(pane.simplified, state.lyricSimplified);
      expect(pane.visible, isTrue, reason: '歌词这一页在台前');
      expect(pane.handle, isNotNull, reason: '从队列切回来要先静默定位');

      await state.setLyricSimplified(false);
      await tester.pump();
      pane = tester.widget<LyricsPane>(find.byType(LyricsPane));
      expect(pane.simplified, isFalse);
      expect(state.activeLyrics.simplified, isFalse);
    });

    testWidgets('歌词 ↔ 队列切换后队列页仍在树上（Offstage 保活，不冷挂载）', (tester) async {
      state.queue.setList(<QueueItem>[
        const QueueItem('m1', 1),
        const QueueItem('m2', 1),
      ]);
      await pump(tester);

      await tester.tap(find.byIcon(AppIcons.queue));
      await tester.pumpAndSettle();
      expect(find.byType(MusicQueuePage), findsOneWidget);
      final queueState = tester.state(find.byType(MusicQueuePage));

      // 切回主态：队列层不再绘制，但整页**没有**被销毁重建。
      await tester.tap(find.byIcon(AppIcons.queue));
      await tester.pumpAndSettle();
      expect(
        find.byType(MusicQueuePage, skipOffstage: false),
        findsOneWidget,
        reason: 'Offstage 保活：历史列表与滚动位置都还在',
      );
      expect(
        find.byType(MusicQueuePage),
        findsNothing,
        reason: '不可见时不参与绘制',
      );
      final offstage = tester.widget<Offstage>(
        find
            .ancestor(
              of: find.byType(MusicQueuePage, skipOffstage: false),
              matching: find.byType(Offstage),
            )
            .first,
      );
      expect(offstage.offstage, isTrue);

      // 再回来：同一个 State，不是冷挂载出来的新页。
      await tester.tap(find.byIcon(AppIcons.queue));
      await tester.pumpAndSettle();
      expect(find.byType(MusicQueuePage), findsOneWidget);
      expect(tester.state(find.byType(MusicQueuePage)), same(queueState));
    });
  });
  group('播放条第二行', () {
    late AppState state;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      state = AppState();
      state.db['m1'] = _song('m1', '晴天', '周杰伦', 'wy:1');
      state.setBook('m1');
      // 有播放进度才会换成歌词行（`hasActiveTrack`）。
      state.position = const Duration(seconds: 5);
    });

    tearDown(() => state.dispose());

    testWidgets('吃同一个共享控制器与同一份繁简（不再自己取词）', (tester) async {
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: ModeScope(
            controller: ModeController(AppMode.music),
            child: MaterialApp(
              home: Scaffold(
                body: MiniPlayerCapsule(
                  state: state,
                  bookId: state.bookId,
                  onOpen: () {},
                  onToggle: () {},
                  onNext: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final line = tester.widget<MiniLyricLine>(find.byType(MiniLyricLine));
      expect(line.controller, same(state.activeLyrics));
      expect(line.simplified, state.lyricSimplified);
    });
  });
}

BookAudio _song(String id, String title, String artist, String rid) => BookAudio(
  id: id,
  title: title,
  artist: artist,
  albumId: 1,
  cover: '',
  palette: CoverPalette.fallback,
  total: 1,
  episodes: <Episode>[Episode(index: 1, rid: rid, name: title, duration: 200)],
);
