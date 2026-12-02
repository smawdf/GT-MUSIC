// Final audit fix pass：播放 / 队列 / 歌词 / 播放页 / 弹层的回归锚点。
//
// 这里只钉「修完之后必须一直成立」的几条契约：
// 1. 交叉淡化交接途中的 pause / seek / dispose 不会二次 complete（StateError），
//    也不会把 isLoading 卡在 true；
// 2. 撞到队列边界之后再往回拖，播完仍然会自动进下一首；
// 3. 随机模式的历史行删除按 raw 下标走（不会删错歌 / 触发 Dismissible 断言），
//    历史 tab 点一行真的开始播放；
// 4. 浅色主题下弹出的深色表 / 深色播放页，文字与强调色仍然是「深底浅字」。

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/audio_crossfade.dart';
import 'package:gt_listen/audio_output.dart';
import 'package:gt_listen/core/meilo_accent.dart';
import 'package:gt_listen/lyric_fallback.dart' show clearLyricFallbackCache;
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/music_search.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/audio_output_sheet.dart';
import 'package:gt_listen/ui/lyrics_view.dart';
import 'package:gt_listen/ui/music_queue_page.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:gt_listen/ui/tune_sheet.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ───────────────────────────── Fake decks ──────────────────────────────

class _FakeDeck implements CrossfadeDeck {
  final List<double> volumes = <double>[];
  String? preparedUrl;
  int playCount = 0;
  int stopCount = 0;
  @override
  bool playing = false;

  @override
  Duration get position => const Duration(seconds: 2);
  @override
  Duration? get duration => const Duration(seconds: 200);

  @override
  Future<void> prepare(String url, [Map<String, String>? headers]) async {
    preparedUrl = url;
    playing = false;
  }

  @override
  Future<void> setVolume(double v) async => volumes.add(v);
  @override
  Future<void> play() async {
    playCount++;
    playing = true;
  }

  @override
  Future<void> pause() async => playing = false;
  @override
  Future<void> stop() async {
    stopCount++;
    playing = false;
  }

  @override
  Future<void> dispose() async => playing = false;
}

// ───────────────────── Fake just_audio platform ────────────────────────

class _FakeAudioPlayer extends AudioPlayerPlatform {
  _FakeAudioPlayer(super.id);

  final StreamController<PlaybackEventMessage> _events =
      StreamController<PlaybackEventMessage>.broadcast();
  final StreamController<PlayerDataMessage> _data =
      StreamController<PlayerDataMessage>.broadcast();
  int playCount = 0;
  bool playing = false;
  double volume = 1.0;
  Duration position = Duration.zero;
  Duration loadedDuration = const Duration(seconds: 200);

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;
  @override
  Stream<PlayerDataMessage> get playerDataMessageStream => _data.stream;

  void emitState({bool playing = true}) {
    this.playing = playing;
    _data.add(PlayerDataMessage(playing: playing, volume: volume, speed: 1.0));
    _events.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.ready,
        updatePosition: position,
        updateTime: DateTime.now(),
        bufferedPosition: Duration.zero,
        duration: loadedDuration,
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
  }

  void emitCompleted() {
    playing = false;
    _data.add(PlayerDataMessage(playing: false, volume: volume, speed: 1.0));
    _events.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.completed,
        updatePosition: loadedDuration,
        updateTime: DateTime.now(),
        bufferedPosition: loadedDuration,
        duration: loadedDuration,
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async {
    volume = request.volume;
    return SetVolumeResponse();
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    playCount++;
    playing = true;
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    playing = false;
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async => SeekResponse();

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    _events.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.ready,
        updatePosition: Duration.zero,
        updateTime: DateTime.now(),
        bufferedPosition: Duration.zero,
        duration: loadedDuration,
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
    return LoadResponse(duration: loadedDuration);
  }

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async => SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
    SetShuffleOrderRequest request,
  ) async => SetShuffleOrderResponse();
  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();
  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async => SetSkipSilenceResponse();
  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
  setAutomaticallyWaitsToMinimizeStalling(
    SetAutomaticallyWaitsToMinimizeStallingRequest request,
  ) async => SetAutomaticallyWaitsToMinimizeStallingResponse();
  @override
  Future<SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse>
  setCanUseNetworkResourcesForLiveStreamingWhilePaused(
    SetCanUseNetworkResourcesForLiveStreamingWhilePausedRequest request,
  ) async => SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse();
  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    await _events.close();
    await _data.close();
    return DisposeResponse();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlatform extends JustAudioPlatform {
  final Map<String, _FakeAudioPlayer> players = <String, _FakeAudioPlayer>{};
  _FakeAudioPlayer? lastPlayer;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final player = players.putIfAbsent(
      request.id,
      () => _FakeAudioPlayer(request.id),
    );
    lastPlayer = player;
    return player;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async => DisposePlayerResponse();

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async => DisposeAllPlayersResponse();
}

// ───────────────────────────── Helpers ─────────────────────────────────

SourceRouter _router() => SourceRouter(
  customSpecs: <SourceSpec>[
    SourceSpec(
      id: 'src_final',
      platform: '测试源',
      name: '主源',
      desc: 'desc',
      seed: 100,
      fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
    ),
  ],
);

BookAudio _musicBook(String id) => BookAudio(
  id: id,
  albumId: id.hashCode,
  title: '歌 $id',
  artist: '歌手',
  cover: '',
  palette: CoverPalette.fallback,
  total: 1,
  episodes: <Episode>[
    Episode(index: 1, rid: id, name: '歌 $id', duration: 200),
  ],
);

BookAudio _queueSong(String id, String title) => BookAudio(
  id: id,
  albumId: 1,
  title: title,
  artist: '周杰伦',
  total: 1,
  cover: '',
  palette: null,
  episodes: <Episode>[
    Episode(index: 1, rid: 'kw:$id', name: title, duration: 180),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ── 1. 交叉淡化交接：pause / seek / dispose 都不能二次 complete ────────
  group('PlayerService 交叉淡化交接安全收尾', () {
    const audioSessionChannel = MethodChannel('com.ryanheise.audio_session');
    late _FakePlatform platform;
    late Directory cacheDirectory;

    setUp(() async {
      cacheDirectory = await Directory.systemTemp.createTemp('gt-final-audio-');
      AudioCache.useDirectory(cacheDirectory);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      platform = _FakePlatform();
      JustAudioPlatform.instance = platform;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(audioSessionChannel, (call) async {
            if (call.method == 'setActive') return true;
            return null;
          });
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(audioSessionChannel, null);
      AudioCache.useDirectory(null);
      if (await cacheDirectory.exists()) {
        await cacheDirectory.delete(recursive: true);
      }
    });

    PlayerService makeService(
      AppState state, {
      CrossfadeDeck Function()? deckFactory,
    }) {
      final service = PlayerService(
        state,
        sources: _router(),
        audioCache: false,
        crossfadeDeckFactory: deckFactory,
      );
      service.isMusic = () => true;
      return service;
    }

    /// 三首歌的队列，当前在第一首；副轨已为目标第二首备好。
    Future<(PlayerService, AppState, _FakeDeck)> startedHandoff() async {
      final s1 = _musicBook('wy:f1');
      final s2 = _musicBook('wy:f2');
      final s3 = _musicBook('wy:f3');
      final state = AppState()
        ..adoptMany(<BookAudio>[s1, s2, s3])
        ..bookId = s1.id
        ..epIndex = 1;
      state.crossFade = true;
      state.markCrossFadeSeconds(3);
      state.queue.setList(<QueueItem>[
        QueueItem(s1.id, 1),
        QueueItem(s2.id, 1),
        QueueItem(s3.id, 1),
      ], startAt: 0);
      state.queue.setAutoPlay(false);

      final deck = _FakeDeck();
      final service = makeService(state, deckFactory: () => deck);
      await service.init();
      await service.load(autoplay: true);
      await Future<void>.delayed(Duration.zero);
      await service.crossfade.prepareNext(
        'wy:f2:1',
        const CrossfadeSource('https://mock.cdn/wy:f2.mp3'),
      );
      expect(service.crossfade.isPreparedFor('wy:f2:1'), isTrue);
      return (service, state, deck);
    }

    test('交接途中 pause()：不抛 StateError，isLoading 立刻回落', () async {
      final (service, state, deck) = await startedHandoff();

      final handoff = service.next(auto: true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(service.isLoading, isTrue, reason: '交接应该正在进行');
      expect(deck.playing, isTrue, reason: '副轨应该已经在混音');

      await service.pause();
      expect(service.isLoading, isFalse, reason: '暂停必须把 isLoading 拉回来');
      await handoff.timeout(const Duration(seconds: 3));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(service.isLoading, isFalse);
      expect(state.playing, isFalse);
      await service.dispose();
    });

    test('交接途中 seek()：不抛 StateError，isLoading 回落', () async {
      final (service, _, deck) = await startedHandoff();

      final handoff = service.next(auto: true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(deck.playing, isTrue);

      await service.seek(const Duration(seconds: 30));
      expect(service.isLoading, isFalse);
      await handoff.timeout(const Duration(seconds: 3));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(service.isLoading, isFalse);
      await service.dispose();
    });

    test('交接途中 dispose()：不抛 StateError', () async {
      final (service, _, deck) = await startedHandoff();

      final handoff = service.next(auto: true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(deck.playing, isTrue);

      await service.dispose();
      expect(service.isLoading, isFalse, reason: '销毁后不该还显示加载中');
      await handoff.timeout(const Duration(seconds: 3));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(service.isLoading, isFalse);
    });

    test('撞到队列边界后往回拖：播完仍会自动进下一首', () async {
      final s1 = _musicBook('wy:b1');
      final s2 = _musicBook('wy:b2');
      final state = AppState()
        ..adoptMany(<BookAudio>[s1, s2])
        ..bookId = s1.id
        ..epIndex = 1;
      state.crossFade = false;
      state.queue.setList(<QueueItem>[QueueItem(s1.id, 1)], startAt: 0);
      state.queue.setAutoPlay(false);
      // 播完即停：撞边界时不该绕回队首，才能干净地验证「补一首再播完会进它」。
      state.queue.setRepeat(RepeatMode.off);

      final service = makeService(state);
      await service.init();
      await service.load(autoplay: true);
      await Future<void>.delayed(Duration.zero);

      final player = platform.lastPlayer!;
      player.position = const Duration(seconds: 1);
      player.emitState();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // 播完：队列里没有下一首，这是一次「撞边界」——一次性闸门被记下。
      player.emitCompleted();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(state.bookId, 'wy:b1', reason: '没有下一首时应该原地停住');

      // 队列补上下一首，用户往回拖（= 重听这一首），再播完必须能自动进下一首。
      state.queue.appendItems(<QueueItem>[QueueItem(s2.id, 1)]);
      await service.seek(Duration.zero);
      player.position = const Duration(seconds: 1);
      player.emitState();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      player.emitCompleted();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(state.bookId, 'wy:b2', reason: 'seek 之后闸门应被清掉，播完自动进下一首');
      expect(service.isLoading, isFalse);
      await service.dispose();
    });
  });

  // ── 2. 待播清单：随机模式的历史行删除 / 历史 tab 点播 ──────────────────
  group('MusicQueuePage 历史行', () {
    late AppState state;
    late PlayerService player;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      state = AppState();
      for (final id in <String>['s1', 's2', 's3', 's4', 's5']) {
        state.db[id] = _queueSong(id, '歌$id');
      }
      player = PlayerService(state);
    });

    Future<void> pumpQueue(
      WidgetTester tester, {
      ValueChanged<QueueItem>? onPlayItem,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 650,
              child: MusicQueuePage(
                state: state,
                player: player,
                onPlayItem: onPlayItem,
                queueTitle: '测试队列',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('随机模式：侧滑删掉历史行删的是那条 raw 项，不抛 Dismissible 异常', (tester) async {
      state.queue.setList(const <QueueItem>[
        QueueItem('s1', 1),
        QueueItem('s2', 1),
        QueueItem('s3', 1),
        QueueItem('s4', 1),
        QueueItem('s5', 1),
      ], startAt: 0, shuffle: true);
      // 把当前曲目挪到播放顺序的末尾，历史区就一定非空。
      state.queue.commitTo(state.queue.playOrder.last);
      expect(state.queue.orderPosition, state.queue.playOrder.length - 1);

      final before = state.queue.items.toList();
      final target = state.queue.playOrder.first;
      await pumpQueue(tester);

      final row = find.byKey(ValueKey('history_${target.bookId}#1#0'));
      expect(row, findsOneWidget, reason: '历史区第一行应该是播放顺序里的第一条');
      final dismissible = find.descendant(
        of: row,
        matching: find.byType(Dismissible),
      );
      expect(dismissible, findsOneWidget);

      await tester.drag(dismissible, const Offset(-420, 0));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(state.queue.items.length, before.length - 1);
      expect(
        state.queue.items.any((x) => x.bookId == target.bookId),
        isFalse,
        reason: '删掉的必须是这一行对应的 raw 项',
      );
      for (final other in before) {
        if (other.bookId == target.bookId) continue;
        expect(
          state.queue.items.any((x) => x.bookId == other.bookId),
          isTrue,
          reason: '别的歌不能跟着消失',
        );
      }
    });

    testWidgets('播放历史 tab 点一行：真的开始播放（不是只改状态）', (tester) async {
      state.setBook('s2');
      state.touchHistory();
      expect(state.history.any((h) => h.id == 's2'), isTrue);

      QueueItem? chosen;
      await pumpQueue(tester, onPlayItem: (item) => chosen = item);

      await tester.tap(
        find.byKey(const ValueKey<String>('queue-history-toggle')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('queue-history-list')), findsOneWidget);

      await tester.tap(find.text('歌s2').first);
      await tester.pumpAndSettle();

      expect(chosen, isNotNull, reason: '历史行必须把播放请求交出去');
      expect(chosen!.bookId, 's2');
    });
  });

  // ── 3. 浅色主题下的深色弹层：文字必须仍是浅色 ──────────────────────────
  group('AudioOutputSheet 深浅', () {
    testWidgets('浅色主题 + 深色纸：行标题用浅色文字', (tester) async {
      final backend = _FakeOutputBackend(<AudioOutputDevice>[
        const AudioOutputDevice(
          id: 'speaker',
          name: '手机扬声器',
          type: AudioOutputType.speaker,
          active: true,
        ),
        const AudioOutputDevice(
          id: 'bt',
          name: 'AirPods Pro',
          type: AudioOutputType.bluetooth,
          active: false,
        ),
      ]);
      final controller = AudioOutputController(backend: backend);
      addTearDown(() {
        controller.dispose();
        backend.close();
      });
      await controller.start();

      await tester.pumpWidget(
        MaterialApp(
          // 关键：应用是浅色主题，弹的却是深色纸。
          theme: ThemeData(brightness: Brightness.light),
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showAudioOutputSheet(
                    context: context,
                    controller: controller,
                    dark: true,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));

      // 非当前设备那行用的是「抽屉自己的深浅」这套文字色（当前那行走强调色）。
      final title = tester.widget<Text>(find.text('AirPods Pro'));
      final color = title.style?.color;
      expect(color, isNotNull, reason: '行标题必须显式取到抽屉自己的深浅色');
      expect(
        color!.computeLuminance(),
        greaterThan(0.5),
        reason: '深色纸上的行标题必须是浅色，不能是浅色主题的近黑',
      );
    });
  });

  // ── 4. 播放页强调色：浅色主题下仍按深色舞台取亮色 ────────────────────
  testWidgets('NowPlaying 在浅色主题下解析出亮色强调色', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    state.db['m1'] = _queueSong('m1', '晴天');
    state.setBook('m1');
    final player = PlayerService(state);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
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

    final star = find.byKey(const ValueKey<String>('am-favorite-star-btn'));
    expect(star, findsOneWidget);
    final icon = tester.widget<Icon>(
      find.descendant(of: star, matching: find.byType(Icon)).first,
    );
    expect(icon.color, isNotNull);
    expect(
      icon.color!.computeLuminance(),
      greaterThan(0.35),
      reason: '深色舞台上的星标必须亮，浅色主题不能把它画成近黑',
    );
    // 深浅两档确实解出了不同的颜色（浅色主题那档压暗过，直接用就会是近黑）。
    final light = MeiloAccent.resolve(
      CoverPalette.fallback.accent,
      isDark: false,
    );
    final dark = MeiloAccent.resolve(
      CoverPalette.fallback.accent,
      isDark: true,
    );
    expect(light.toARGB32(), isNot(dark.toARGB32()));
  });

  // ── 5. 换源表：慢平台的结果不能盖到新平台上 ──────────────────────────
  testWidgets('TuneSheetContent 快速切平台：旧平台的慢响应被丢弃', (tester) async {
    final search = MusicSongSearch(
      getter: (uri, headers) async {
        if (uri.host.contains('qq.com')) {
          // 慢的一轮：先让用户切到酷狗，再回来。
          await Future<void>.delayed(const Duration(milliseconds: 300));
          return '{"code":0,"data":{"song":{"list":[{"songmid":"MID1",'
              '"songname":"旧平台结果","interval":200}]}}}';
        }
        if (uri.host.contains('kugou')) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return '{"data":{"info":[{"hash":"HASH1","songname":"新平台结果",'
              '"singername":"酷狗歌手","duration":100}]}}';
        }
        return '{}';
      },
    );
    addTearDown(search.dispose);

    final currentRid = 'qq:MID0';
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            height: 900,
            child: TuneSheetContent(
              seed: '透明 G.E.M.邓紫棋',
              currentRid: currentRid,
              wanted: MusicQuality.k320,
              showQuality: false,
              dark: true,
              search: search,
            ),
          ),
        ),
      ),
    );
    // 第一轮（QQ，慢）已经发出，还没回来。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));

    // 切到酷狗。
    await tester.tap(find.text('QQ音乐').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('酷狗').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    expect(find.text('新平台结果'), findsOneWidget);
    expect(find.text('酷狗 · 前 1 首结果'), findsOneWidget);

    // 旧的 QQ 慢响应此刻才回来：必须被丢掉。
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('新平台结果'), findsOneWidget);
    expect(find.text('旧平台结果'), findsNothing);
    expect(find.text('酷狗 · 前 1 首结果'), findsOneWidget);
  });

  // ── 6. 译 / 音 胶囊：控制条出现时必须抬到它上面 ────────────────────────
  group('LyricsPane 语言胶囊避让底部控制条', () {
    setUp(clearLyricFallbackCache);

    final lrc = LyricParser.parse(
      '[00:01.00]hello\n[00:10.00]world',
      translation: '[00:01.00]你好\n[00:10.00]世界',
      romaji: '[00:01.00]哈喽\n[00:10.00]沃德',
    );

    Widget host({required bool controlsVisible, required double controlsTop}) {
      return MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: SizedBox(
            width: 360,
            height: 600,
            child: LyricsPane(
              rid: 'wy:99001',
              music: true,
              position: const Duration(seconds: 11),
              tracking: 0.7,
              onTap: () {},
              loader: (_) async => lrc,
              controlsVisible: controlsVisible,
              controlsTop: controlsTop,
              showTranslation: true,
              onToggleTranslation: () {},
              onToggleRomaji: () {},
            ),
          ),
        ),
      );
    }

    testWidgets('控制条可见时胶囊抬到控制条之上，收起后落回底部', (tester) async {
      final paneTop = 0.0;
      await tester.pumpWidget(host(controlsVisible: true, controlsTop: 460));
      await tester.pumpAndSettle();

      final pills = find.byKey(const ValueKey('lyric-lang-pills'));
      expect(pills, findsOneWidget);
      final upRect = tester.getRect(pills);
      expect(
        upRect.bottom,
        lessThan(paneTop + 460),
        reason: '胶囊不能压在控制条上（bottom 应该 > 12）',
      );

      await tester.pumpWidget(host(controlsVisible: false, controlsTop: 460));
      await tester.pumpAndSettle();
      final downRect = tester.getRect(pills);
      expect(
        downRect.bottom,
        greaterThan(paneTop + 540),
        reason: '控制条收起后胶囊应该落回贴底的位置',
      );
      expect(downRect.bottom, greaterThan(upRect.bottom));
    });
  });
}

// ───────────────────── Fake audio output backend ───────────────────────

class _FakeOutputBackend implements AudioOutputBackend {
  _FakeOutputBackend(this.devices);

  List<AudioOutputDevice> devices;
  final StreamController<List<AudioOutputDevice>> _changes =
      StreamController<List<AudioOutputDevice>>.broadcast();

  @override
  Future<List<AudioOutputDevice>> listDevices() async =>
      List<AudioOutputDevice>.from(devices);

  @override
  Future<bool> openSystemOutputPicker() async => true;

  @override
  Future<bool> selectDevice(String deviceId) async => true;

  @override
  Stream<List<AudioOutputDevice>> watchDevices() => _changes.stream;

  Future<void> close() => _changes.close();
}
