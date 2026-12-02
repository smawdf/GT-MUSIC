// Task 43：Now Playing Tier 2 Apple Music 灵魂升级 + 真实可变声波音量图标。
//
// 覆盖：volumeWaveTier 与可见声波弧、歌词横扫/级联/和声、渐进间奏点、
// AutoPlay 相似歌曲预览、MoreActionsSheet 曲目卡与四宫格、歌词海报系统分享。

import 'dart:typed_data' show Uint8List;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/interlude_dots.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/lyric_share_sheet.dart';
import 'package:gt_listen/ui/lyrics_view.dart';
import 'package:gt_listen/ui/more_actions.dart';
import 'package:gt_listen/ui/music_queue_page.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:gt_listen/ui/toast.dart' show toastMsg;
import 'package:shared_preferences/shared_preferences.dart';

BookAudio _song({
  required String id,
  required String title,
  required String artist,
  String rid = 'wy:1',
}) =>
    BookAudio(
      id: id,
      albumId: id.hashCode & 0x7fffffff,
      title: title,
      artist: artist,
      total: 1,
      cover: '',
      palette: null,
      episodes: [
        Episode(index: 1, rid: rid, name: title, duration: 215),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    toastMsg.value = '';
  });

  tearDown(() => toastMsg.value = '');

  // ── 1. 音量：volumeWaveTier + 可见矢量弧 ──────────────────────────────
  group('音量可变声波', () {
    test('volumeWaveTier 四段边界', () {
      expect(volumeWaveTier(0), 0);
      expect(volumeWaveTier(0.01), 0);
      expect(volumeWaveTier(0.02), 1);
      expect(volumeWaveTier(0.35), 1);
      expect(volumeWaveTier(0.36), 2);
      expect(volumeWaveTier(0.70), 2);
      expect(volumeWaveTier(0.71), 3);
      expect(volumeWaveTier(1.0), 3);
    });

    testWidgets('右端有可见 CustomPaint 声波弧，左端没有', (tester) async {
      final state = AppState();
      state.db['m1'] = _song(id: 'm1', title: '晴天', artist: '周杰伦');
      state.setBook('m1');
      final player = PlayerService(state);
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

      // 一颗真实可见的矢量声波层，左右各一颗喇叭图标（volumeUp 恰好一颗）。
      expect(
        find.byKey(const ValueKey<String>('am-volume-wave-arcs')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('am-volume-speaker-icon')),
        findsNWidgets(2),
      );
      expect(find.byIcon(AppIcons.volumeUp), findsOneWidget);
      player.dispose();
    });
  });

  // ── 2. 歌词：纯函数 + ShaderMask 扫光 ──────────────────────────────────
  group('歌词横扫与级联', () {
    setUp(clearLyricFallbackCache);

    test('lyricCascadeDelayMs：距离 × 35，封顶 6，reduced 归零', () {
      expect(lyricCascadeDelayMs(0), 0);
      expect(lyricCascadeDelayMs(1), 35);
      expect(lyricCascadeDelayMs(-3), 105);
      expect(lyricCascadeDelayMs(6), 210);
      expect(lyricCascadeDelayMs(7), 210);
      expect(lyricCascadeDelayMs(100), 210);
      expect(lyricCascadeDelayMs(3, reduced: true), 0);
    });

    test('lyricWordSweepStop：夹到 0..1', () {
      expect(lyricWordSweepStop(-1), 0);
      expect(lyricWordSweepStop(0), 0);
      expect(lyricWordSweepStop(0.42), 0.42);
      expect(lyricWordSweepStop(1), 1);
      expect(lyricWordSweepStop(2), 1);
    });

    testWidgets('逐字扫光中挂载 ShaderMask，并保持字形微浮 key', (tester) async {
      final worded = LyricParser.parseYrc('[1000,6000](1000,6000,0)你好世界');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 308,
              height: 308,
              child: LyricsPane(
                rid: 'wy:1',
                position: const Duration(milliseconds: 2000),
                tracking: 0,
                onTap: () {},
                playing: true,
                loader: (_) async => worded,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));

      // 当前行正在扫第一个字：横向渐变扫光遮罩存在；字形微浮 key 仍在。
      expect(
        find.byKey(const ValueKey<String>('lyric-word-sweep')),
        findsOneWidget,
      );
      expect(find.byKey(kLyricGlyphLiftKey), findsOneWidget);
    });
  });

  // ── 3. 渐进间奏点 ────────────────────────────────────────────────────
  group('渐进间奏点', () {
    test('dotProgress：三点依次在 0..0.30 / 0.30..0.60 / 0.60..0.90 填充', () {
      expect(InterludeDotsPolicy.dotProgress(0, 0), 0);
      expect(InterludeDotsPolicy.dotProgress(0, 0.15), closeTo(0.5, 1e-9));
      expect(InterludeDotsPolicy.dotProgress(0, 0.30), 1);
      expect(InterludeDotsPolicy.dotProgress(1, 0.30), 0);
      expect(InterludeDotsPolicy.dotProgress(1, 0.45), closeTo(0.5, 1e-9));
      expect(InterludeDotsPolicy.dotProgress(2, 0.60), 0);
      expect(InterludeDotsPolicy.dotProgress(2, 0.75), closeTo(0.5, 1e-9));
      expect(InterludeDotsPolicy.dotProgress(2, 0.90), 1);
      expect(InterludeDotsPolicy.dotProgress(0, 1), 1);
    });

    test('exitScale：0.90 前恒 1，之后平滑收到 0', () {
      expect(InterludeDotsPolicy.exitScale(0), 1);
      expect(InterludeDotsPolicy.exitScale(0.9), 1);
      expect(InterludeDotsPolicy.exitScale(0.95), closeTo(0.5, 1e-9));
      expect(InterludeDotsPolicy.exitScale(1), 0);
    });

    testWidgets('progress 模式渲染三点且不挂悬挂 ticker', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                height: 80,
                child: InterludeDots(em: 100, color: Colors.white, progress: 0.5),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(InterludeDots),
          matching: find.byType(Container),
        ),
        findsNWidgets(3),
      );
    });
  });

  // ── 4. AutoPlay 相似歌曲预览 ──────────────────────────────────────────
  group('AutoPlay 预览', () {
    test('buildAutoPlayPreviewSongs：过滤已在队列/已划掉/非音乐单曲，同歌手优先', () {
      final state = AppState();
      state.db['cur'] = _song(id: 'cur', title: '晴天', artist: '周杰伦');
      state.db['same'] = _song(id: 'same', title: '七里香', artist: '周杰伦');
      state.db['other'] = _song(id: 'other', title: '稻香', artist: '周杰伦');
      state.db['foreign'] =
          _song(id: 'foreign', title: 'Someone', artist: 'Taylor');
      state.db['audio'] = BookAudio(
        id: 'audio',
        albumId: 5,
        title: '有声书',
        artist: '说书人',
        total: 10,
        cover: '',
        palette: null,
        episodes: [
          Episode(index: 1, rid: '', name: '第一回', duration: 100),
        ],
      );
      final queue = PlayQueue()
        ..setList(const [QueueItem('cur', 1)], startAt: 0);

      final picked = buildAutoPlayPreviewSongs(state, queue);
      // 同歌手两首在前，外歌手在后；队列里的 cur 与非音乐 book 都不出现。
      expect(picked.map((s) => s.id).toList(), [
        'same',
        'other',
        'foreign',
      ]);
      expect(
        buildAutoPlayPreviewSongs(
          state,
          queue,
          dismissed: const {'same'},
        ).map((s) => s.id).toList(),
        ['other', 'foreign'],
      );
      expect(
        buildAutoPlayPreviewSongs(state, queue, limit: 1).length,
        1,
      );
    });

    testWidgets('预览列表可点播 / + 追加 / ✕ 划掉', (tester) async {
      final state = AppState();
      state.db['cur'] = _song(id: 'cur', title: '晴天', artist: '周杰伦');
      state.db['rec'] = _song(
        id: 'rec',
        title: '七里香',
        artist: '周杰伦',
        rid: 'wy:rec',
      );
      state.db['rec2'] = _song(
        id: 'rec2',
        title: '稻香',
        artist: '周杰伦',
        rid: 'wy:rec2',
      );
      state.queue.setList(const [QueueItem('cur', 1)], startAt: 0);
      state.queue.setAutoPlay(true);

      await tester.pumpWidget(
        MaterialApp(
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

      final list = find.byKey(const ValueKey('queue-autoplay-preview-list'));
      expect(list, findsOneWidget);
      expect(find.text('自动播放 · 相似音乐'), findsOneWidget);

      // 点整行：立刻入队并切到那首歌。
      await tester.tap(find.text('七里香'));
      await tester.pumpAndSettle();
      expect(state.queue.current, const QueueItem('rec', 1));

      // 重置为初始状态，再测 + 与 ✕。
      state.queue.setList(const [QueueItem('cur', 1)], startAt: 0);
      state.queue.setAutoPlay(true);
      await tester.pumpAndSettle();

      // +：只追加，不切歌。
      await tester.tap(
        find.byKey(const ValueKey<String>('queue-autoplay-add-rec')),
      );
      await tester.pumpAndSettle();
      expect(state.queue.items.map((e) => e.bookId), contains('rec'));
      expect(state.queue.current, const QueueItem('cur', 1));

      // ✕：把另一首从预览里划掉（它没被 + 加进队列，仍在预览里）。
      expect(
        find.byKey(const ValueKey<String>('queue-autoplay-dismiss-rec2')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('queue-autoplay-dismiss-rec2')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('queue-autoplay-dismiss-rec2')),
        findsNothing,
      );
    });
  });

  // ── 5. MoreActionsSheet 曲目卡 ────────────────────────────────────────
  group('更多操作曲目卡', () {
    Future<void> pumpSheet(
      WidgetTester tester, {
      String? trackTitle,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showMoreActionsSheet(
                    context: context,
                    dark: false,
                    sortOrder: MoreSortOrder.frequency,
                    customOrder: const <String>[],
                    liked: false,
                    sourceLabel: '',
                    sleepLabel: null,
                    onPick: (_) {},
                    onSort: (_) {},
                    onCustomOrder: (_) {},
                    trackTitle: trackTitle,
                    trackArtist: '周杰伦',
                    trackCoverUrl: '',
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('给 trackTitle 时挂曲目卡 + 四宫格', (tester) async {
      await pumpSheet(tester, trackTitle: '晴天');
      expect(
        find.byKey(const ValueKey<String>('more-track-header-card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('more-quick-tile-strip')),
        findsOneWidget,
      );
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('周杰伦'), findsOneWidget);
      expect(find.text('加歌单'), findsOneWidget);
      expect(find.text('分享歌词'), findsOneWidget);
      expect(find.text('查看艺人'), findsOneWidget);
    });

    testWidgets('不给 trackTitle 时两块都不挂载', (tester) async {
      await pumpSheet(tester);
      expect(
        find.byKey(const ValueKey<String>('more-track-header-card')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('more-quick-tile-strip')),
        findsNothing,
      );
    });
  });

  // ── 6. 歌词海报系统分享 ────────────────────────────────────────────────
  group('歌词海报系统分享', () {
    const palette = CoverPalette(
      base: Color(0xFFFAF0E9),
      deep: Color(0xFFE7D6C8),
      accent: Color(0xFFE23A4A),
    );

    Future<void> pumpShareSheet(
      WidgetTester tester, {
      required LyricShareSystemHandler handler,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LyricShareSheet(
              title: '晴天',
              artist: '周杰伦',
              coverUrl: '',
              palette: palette,
              lines: [
                LyricLine(at: Duration.zero, text: '第一句'),
              ],
              initialIndex: 0,
              dark: false,
              onExportPng: () async =>
                  Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47]),
              onSystemShare: handler,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('分享海报按钮把非空 PNG 交给 onSystemShare', (tester) async {
      Uint8List? received;
      String? receivedTitle;
      await pumpShareSheet(
        tester,
        handler: (bytes, title, text) async {
          received = bytes;
          receivedTitle = title;
          return true;
        },
      );
      await tester.tap(find.byKey(kLyricShareSystemKey));
      await tester.pumpAndSettle();

      expect(received, isNotNull);
      expect(received!.isNotEmpty, isTrue);
      expect(receivedTitle, '晴天');
    });

    testWidgets('onSystemShare 返回 false 时优雅回落不抛错', (tester) async {
      await pumpShareSheet(tester, handler: (_, _, _) async => false);
      await tester.tap(find.byKey(kLyricShareSystemKey));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(kLyricShareSystemKey), findsOneWidget);
    });
  });
}
