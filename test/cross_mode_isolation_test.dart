// Task 32：跨模式数据隔离专项验收。
//
// 覆盖：Replay 音乐回忆隔离、AutoPlay/musicSeed 过滤、隐私模式断点零落盘、
// 多集队列 EqualizerBars 精确匹配 epIndex、单 P B 站不被音乐首页劫持。

import 'dart:convert';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/listening_stats.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/music_queue_page.dart';

import 'player_service_test.dart' show FakeJustAudioPlatform;

// ── 夹具 ──────────────────────────────────────────────────────────────────

BookAudio musicTrack(int i) => BookAudio(
  id: 'wy:$i',
  title: '歌曲 $i',
  artist: '歌手 $i',
  albumId: i,
  cover: '',
  palette: null,
  total: 1,
  episodes: [
    Episode(index: 1, rid: 'wy:$i', name: '歌曲 $i', duration: 180),
  ],
);

BookAudio biliSingle() => BookAudio(
  id: 'bili:BVsolo',
  title: '单 P 视频',
  artist: 'UP 主',
  albumId: 1,
  cover: '',
  palette: null,
  total: 1,
  episodes: [
    Episode(
      index: 1,
      rid: 'bili:BVsolo:101',
      name: '单 P 视频',
      duration: 240,
    ),
  ],
);

BookAudio audioBook(int total) => BookAudio(
  id: 'b1',
  title: '有声书',
  artist: '主播',
  albumId: 100,
  cover: '',
  palette: CoverPalette.fallback,
  total: total,
  episodes: [
    for (var i = 1; i <= total; i++)
      Episode(index: i, rid: 'rid_$i', name: '第$i回', duration: 1200),
  ],
);

SourceRouter fixtureRouter() => SourceRouter(
  byteProbe: (_) async => 10 << 20,
  customSpecs: [
    SourceSpec(
      id: 'fixture',
      platform: 'fixture',
      name: 'fixture',
      desc: '',
      seed: 100,
      fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeJustAudioPlatform platform;
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    platform = FakeJustAudioPlatform();
    JustAudioPlatform.instance = platform;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (call) async => call.method == 'setActive' ? true : null,
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          null,
        );
  });

  // ── 1. isReplayMusicItem ────────────────────────────────────────────────
  group('isReplayMusicItem', () {
    test('音乐单曲与本地曲目 → true', () {
      expect(
        isReplayMusicItem(bookId: 'w:1', rid: 'wy:1', totalEpisodes: 1),
        isTrue,
      );
      expect(
        isReplayMusicItem(bookId: 'q:1', rid: 'qq:1', totalEpisodes: 1),
        isTrue,
      );
      expect(
        isReplayMusicItem(bookId: 'g:1', rid: 'kg:1', totalEpisodes: 1),
        isTrue,
      );
      expect(
        isReplayMusicItem(bookId: 'local:12', rid: 'local:12'),
        isTrue,
      );
      // rid 为空的 HistoryEntry 兜底：按本地书 id 的源前缀判断。
      expect(isReplayMusicItem(bookId: 'w:1'), isTrue);
      expect(isReplayMusicItem(bookId: 'local:12'), isTrue);
    });

    test('多集听书 / B 站 / 蜻蜓 / 酷我听书 / 回声 → false', () {
      // 多回目一律 false。
      expect(
        isReplayMusicItem(bookId: 'w:1', rid: 'wy:1', totalEpisodes: 2),
        isFalse,
      );
      // 单 P 但 rid 不是音乐平台前缀。
      expect(
        isReplayMusicItem(
          bookId: 'bili:BVsolo',
          rid: 'bili:BVsolo:101',
        ),
        isFalse,
      );
      // 酷我听书走裸数字 rid（source.dart 的 kuwoRid），不是 kw: 音乐前缀。
      for (final rid in ['q:101', 't78:abc', 'e:101176', '474678847']) {
        expect(
          isReplayMusicItem(bookId: 'x', rid: rid),
          isFalse,
          reason: '$rid 不应进音乐回忆',
        );
      }
      // rid 为空时非音乐书 id 也 false。
      expect(isReplayMusicItem(bookId: 'b1'), isFalse);
      expect(isReplayMusicItem(bookId: 'bili:BV1xx'), isFalse);
    });
  });

  // ── 2. 隐私模式断点零落盘 ───────────────────────────────────────────────
  group('AppState.savePlayback 隐私模式', () {
    test('pauseListeningHistory=true 时不写任何断点；关闭后恢复正常', () async {
      final state = AppState()
        ..bookId = 'w:1'
        ..epIndex = 1
        ..position = const Duration(seconds: 120)
        ..playing = true;

      state.markPauseListeningHistory(true);
      await state.savePlayback(force: true);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('pb.book'), isFalse);
      expect(prefs.containsKey('pb.ep'), isFalse);
      expect(prefs.containsKey('pb.pos'), isFalse);
      expect(prefs.containsKey('pb.bookResume.v1'), isFalse);
      // 内存播放状态完整保留。
      expect(state.bookId, 'w:1');
      expect(state.position, const Duration(seconds: 120));

      state.markPauseListeningHistory(false);
      await state.savePlayback(force: true);
      expect(prefs.getString('pb.book'), 'w:1');
      expect(prefs.getInt('pb.ep'), 1);
      expect(prefs.getInt('pb.pos'), 120);
      final resume = jsonDecode(prefs.getString('pb.bookResume.v1')!) as Map;
      expect(resume['w:1']['pos'], 120);
    });
  });

  // ── 3. isActiveMusicTrack epIndex 精确匹配 ──────────────────────────────
  group('isActiveMusicTrack(epIndex:)', () {
    test('当前播 (b1,1) 时第 1 集 true、第 2 集 false', () {
      final state = AppState()
        ..bookId = 'b1'
        ..epIndex = 1
        ..playing = true;
      state.db['b1'] = audioBook(3);

      expect(
        isActiveMusicTrack(state, bookId: 'b1', epIndex: 1),
        isTrue,
      );
      expect(
        isActiveMusicTrack(state, bookId: 'b1', epIndex: 2),
        isFalse,
      );
      expect(
        isActiveMusicTrack(state, bookId: 'b2', epIndex: 1),
        isFalse,
      );
      // epIndex=null 保持向后兼容：只看 bookId。
      expect(isActiveMusicTrack(state, bookId: 'b1'), isTrue);
    });
  });

  // ── 4. MusicQueuePage 多集书只亮当前一集 ────────────────────────────────
  testWidgets('同一多集书的 3 集只有正在播那 1 集显示 EqualizerBars', (
    tester,
  ) async {
    final state = AppState()
      ..bookId = 'b1'
      ..epIndex = 2
      ..playing = true;
    state.adoptMany([audioBook(3)]);
    state.queue.setList(const [
      QueueItem('b1', 1),
      QueueItem('b1', 2),
      QueueItem('b1', 3),
    ], startAt: 1);

    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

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
    await tester.pump();
    await tester.pump();

    final eq = find.byKey(const ValueKey<String>('active-equalizer-bars'));
    // 当前曲 header 渲染唯一一个波形；待播列表里的第 1/3 集都不能亮。
    expect(eq, findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('music_queue_header_root')),
        matching: eq,
      ),
      findsOneWidget,
    );
    // 第 1 集在已播放区，第 3 集在待播区，二者都不能亮波形。
    for (final key in ['history_b1#1#0', 'queue_b1#3#2']) {
      expect(find.byKey(ValueKey<String>(key)), findsOneWidget, reason: '$key 应存在');
      expect(
        find.descendant(
          of: find.byKey(ValueKey<String>(key)),
          matching: eq,
        ),
        findsNothing,
      );
    }
  });

  // ── 5. 单 P B 站视频不被 musicSeed 劫持 ─────────────────────────────────
  test('单 P B 站视频在单元素队列调用 next() 不被 musicSeed 劫持', () async {
    final state = AppState();
    state.adoptMany([biliSingle(), musicTrack(1), musicTrack(2)]);
    state.setBook('bili:BVsolo');
    state.epIndex = 1;
    state.crossFade = false;
    state.preloadAhead = 0;
    state.setMusicSeed([musicTrack(1), musicTrack(2)]);
    state.queue.setSingle('bili:BVsolo', 1);

    final player = PlayerService(
      state,
      sources: fixtureRouter(),
      audioCache: false,
    )..isMusic = () => true;
    addTearDown(player.dispose);
    await player.init();
    await player.load();

    await player.next();
    expect(state.bookId, 'bili:BVsolo');
    expect(state.epIndex, 1);
    // 队列没有被音乐种子改写。
    expect(state.queue.length, 1);
    expect(state.queue.items.single.bookId, 'bili:BVsolo');
  });

  // ── 6. _defaultAutoPlayFetcher 过滤非音乐 seed ──────────────────────────
  test('musicSeed 中混入听书 / B 站时 AutoPlay 自动过滤非音乐项', () async {
    final state = AppState();
    state.adoptMany([
      musicTrack(1),
      musicTrack(2),
      musicTrack(3),
      audioBook(3),
      biliSingle(),
    ]);
    state.setBook('wy:1');
    state.epIndex = 1;
    state.crossFade = false;
    state.preloadAhead = 0;
    state.queue.setSingle('wy:1', 1);
    state.queue.setAutoPlay(true);
    state.setMusicSeed([
      musicTrack(1),
      musicTrack(2),
      audioBook(3),
      musicTrack(3),
      biliSingle(),
    ]);

    final player = PlayerService(
      state,
      sources: fixtureRouter(),
      audioCache: false,
    )..isMusic = () => true;
    addTearDown(player.dispose);
    await player.init();
    await player.load();

    // 不注入 autoPlayFetcher → 走真实默认 fetcher。auto=true + autoPlay=true
    // 会在队尾触发 _fillAutoPlay，把过滤后的音乐曲目追加进队列。
    await player.next(auto: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final appended = state.queue.items
        .skip(1)
        .map((item) => item.bookId)
        .toList();
    expect(appended, isNotEmpty);
    expect(appended, contains('wy:2'));
    for (final id in appended) {
      final rid = state.episode(id, 1)?.rid ?? '';
      expect(MusicPlatform.fromRid(rid), isNotNull, reason: '$id 不是音乐曲目');
    }
    // 听书与 B 站绝不能被塞进续播队列。
    expect(appended, isNot(contains('b1')));
    expect(appended, isNot(contains('bili:BVsolo')));
  });
}
