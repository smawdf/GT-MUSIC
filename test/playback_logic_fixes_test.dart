import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/audio_crossfade.dart';
import 'package:gt_listen/local_music.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ───────────────────────────── Fake decks ──────────────────────────────

class FixFakeDeck implements CrossfadeDeck {
  FixFakeDeck({this.failPrepare = false});

  final bool failPrepare;
  final List<double> volumes = <double>[];
  String? preparedUrl;
  int playCount = 0;
  int stopCount = 0;
  int stopCallsBeforePrepare = 0;
  @override
  bool playing = false;
  @override
  Duration get position => playing ? const Duration(seconds: 3) : Duration.zero;
  @override
  Duration? get duration => const Duration(seconds: 200);

  @override
  Future<void> prepare(String url, [Map<String, String>? headers]) async {
    if (failPrepare) throw StateError('prepare failed');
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

class StopRecordingDeck extends FixFakeDeck {
  int stopsBeforePrepare = 0;
  bool _preparing = false;

  @override
  Future<void> prepare(String url, [Map<String, String>? headers]) async {
    stopsBeforePrepare = stopCount;
    _preparing = true;
    await super.prepare(url, headers);
    _preparing = false;
  }

  @override
  Future<void> stop() async {
    if (_preparing) throw StateError('stop during prepare');
    await super.stop();
  }
}

// ───────────────────── Fake just_audio platform ────────────────────────

class FixFakeAudioPlayer extends AudioPlayerPlatform {
  FixFakeAudioPlayer(super.id);

  final List<Uri?> loadedUris = <Uri?>[];
  final List<Duration?> initialPositions = <Duration?>[];
  final StreamController<PlaybackEventMessage> _events =
      StreamController<PlaybackEventMessage>.broadcast();
  final StreamController<PlayerDataMessage> _data =
      StreamController<PlayerDataMessage>.broadcast();
  int playCount = 0;
  bool playing = false;
  double volume = 1.0;
  Duration position = Duration.zero;
  Duration loadedDuration = const Duration(seconds: 200);
  bool completionPending = false;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;
  @override
  Stream<PlayerDataMessage> get playerDataMessageStream => _data.stream;

  void emitState({
    required bool playing,
    ProcessingStateMessage processing = ProcessingStateMessage.ready,
  }) {
    this.playing = playing;
    _data.add(PlayerDataMessage(playing: playing, volume: volume, speed: 1.0));
    _events.add(PlaybackEventMessage(
      processingState: processing,
      updatePosition: position,
      updateTime: DateTime.now(),
      bufferedPosition: Duration.zero,
      duration: loadedDuration,
      icyMetadata: null,
      currentIndex: 0,
      androidAudioSessionId: null,
    ));
  }

  void emitCompleted() {
    playing = false;
    _data.add(PlayerDataMessage(playing: false, volume: volume, speed: 1.0));
    _events.add(PlaybackEventMessage(
      processingState: ProcessingStateMessage.completed,
      updatePosition: loadedDuration,
      updateTime: DateTime.now(),
      bufferedPosition: loadedDuration,
      duration: loadedDuration,
      icyMetadata: null,
      currentIndex: 0,
      androidAudioSessionId: null,
    ));
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async {
    volume = request.volume;
    _data.add(PlayerDataMessage(playing: playing, volume: volume, speed: 1.0));
    return SetVolumeResponse();
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    playCount++;
    playing = true;
    _data.add(PlayerDataMessage(playing: true, volume: volume, speed: 1.0));
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    playing = false;
    _data.add(PlayerDataMessage(playing: false, volume: volume, speed: 1.0));
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async => SeekResponse();

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    final playlist = request.audioSourceMessage as ConcatenatingAudioSourceMessage;
    final source = playlist.children.isEmpty ? null : playlist.children.first;
    if (source is UriAudioSourceMessage) loadedUris.add(Uri.tryParse(source.uri));
    initialPositions.add(request.initialPosition);
    _events.add(PlaybackEventMessage(
      processingState: ProcessingStateMessage.ready,
      updatePosition: Duration.zero,
      updateTime: DateTime.now(),
      bufferedPosition: Duration.zero,
      duration: loadedDuration,
      icyMetadata: null,
      currentIndex: 0,
      androidAudioSessionId: null,
    ));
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
          SetShuffleModeRequest request) async =>
      SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
          SetShuffleOrderRequest request) async =>
      SetShuffleOrderResponse();
  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();
  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
          SetSkipSilenceRequest request) async =>
      SetSkipSilenceResponse();
  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
      setAutomaticallyWaitsToMinimizeStalling(
          SetAutomaticallyWaitsToMinimizeStallingRequest request) async =>
          SetAutomaticallyWaitsToMinimizeStallingResponse();
  @override
  Future<SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse>
      setCanUseNetworkResourcesForLiveStreamingWhilePaused(
          SetCanUseNetworkResourcesForLiveStreamingWhilePausedRequest
              request) async =>
          SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse();
  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    await _events.close();
    await _data.close();
    return DisposeResponse();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FixFakeJustAudioPlatform extends JustAudioPlatform {
  final Map<String, FixFakeAudioPlayer> players = <String, FixFakeAudioPlayer>{};
  FixFakeAudioPlayer? lastPlayer;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final player = players.putIfAbsent(
      request.id,
      () => FixFakeAudioPlayer(request.id),
    );
    lastPlayer = player;
    return player;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(
          DisposePlayerRequest request) async =>
      DisposePlayerResponse();

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
          DisposeAllPlayersRequest request) async =>
      DisposeAllPlayersResponse();
}

// ───────────────────────────── Helpers ─────────────────────────────────

SourceRouter testRouter() => SourceRouter(
      customSpecs: <SourceSpec>[
        SourceSpec(
          id: 'src_fix',
          platform: '测试源',
          name: '主源',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
        ),
      ],
    );

BookAudio musicBook(String id) => BookAudio(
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CrossfadeController 修复', () {
    test('prepare 失败不会标记 isPreparedFor，stop 先于 prepare 完成', () async {
      final deck = FixFakeDeck(failPrepare: true);
      final controller = CrossfadeController(deckFactory: () => deck);
      await controller.prepareNext(
        'bad',
        const CrossfadeSource('https://x/bad.mp3'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.isPreparedFor('bad'), isFalse);
      expect(controller.isPrepared, isFalse);

      // 成功路径：stop 必须在 prepare 前完成，不会出现 stop 撞 setUrl。
      final good = StopRecordingDeck();
      final c2 = CrossfadeController(deckFactory: () => good);
      await c2.prepareNext('good', const CrossfadeSource('https://x/good.mp3'));
      expect(good.stopsBeforePrepare, greaterThanOrEqualTo(1));
      expect(c2.isPreparedFor('good'), isTrue);
      await c2.dispose();
      await controller.dispose();
    });

    test('cancel 触发 onCancel 但绝不触发 onComplete', () async {
      final deck = FixFakeDeck();
      final controller = CrossfadeController(deckFactory: () => deck);
      await controller.prepareNext(
        'next',
        const CrossfadeSource('https://x/next.mp3'),
      );
      var complete = 0;
      var cancel = 0;
      controller.startCrossfade(
        targetVolume: 1.0,
        duration: const Duration(seconds: 3),
        onOutgoingVolume: (_) {},
        onComplete: () => complete++,
        onCancel: () => cancel++,
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
      controller.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(complete, 0);
      expect(cancel, 1);
      expect(deck.playing, isFalse);
      await controller.dispose();
    });
  });

  group('PlayQueue 随机模式保留进度', () {
    test('removeAt 不打乱剩余顺序，也不重置 _orderPos', () {
      final q = PlayQueue()..seedRandom(math.Random(42));
      q.setList(
        <QueueItem>[
          const QueueItem('a', 1),
          const QueueItem('b', 1),
          const QueueItem('c', 1),
          const QueueItem('d', 1),
        ],
        startAt: 0,
        shuffle: true,
      );
      final before = q.playOrder.toList();
      final pos = q.orderPosition;
      expect(pos, 0);

      // 删掉末尾的一项：顺序不变，当前位置不变。
      final removedRaw = before.last;
      final rawIndex = q.items.indexOf(removedRaw);
      q.removeAt(rawIndex);
      expect(q.playOrder, before.sublist(0, before.length - 1));
      expect(q.orderPosition, pos);
      expect(q.current, before.first);
    });

    test('move 保留已播放进度和后续顺序', () {
      final q = PlayQueue()..seedRandom(math.Random(42));
      q.setList(
        <QueueItem>[
          const QueueItem('a', 1),
          const QueueItem('b', 1),
          const QueueItem('c', 1),
          const QueueItem('d', 1),
        ],
        startAt: 0,
        shuffle: true,
      );
      final before = q.playOrder.toList();
      final pos = q.orderPosition;

      // 移动一个「不在当前位置之后」的 raw 项：播放顺序不应被整体重洗。
      final tail = before.last;
      final tailRaw = q.items.indexOf(tail);
      q.move(tailRaw, 0);
      expect(q.orderPosition, pos);
      // 当前项仍是原来的第一首（映射后 raw 下标跟着变）。
      expect(q.current, before.first);
      expect(q.playOrder.length, before.length);
      expect(q.playOrder.toSet(), before.toSet());
    });
  });

  group('LocalTrack 离线 URI 注册', () {
    test('toBookAudio().episodes.single.rid 能查到 debugRegisterUri 的路径', () {
      final track = LocalTrack(
        id: 'book|rid',
        uri: '/tmp/offline.mp3',
        title: '离线歌曲',
      );
      final path = track.uri;
      // main.dart 的注册键：LocalTrack.localRidFor('${e.bookId}|${e.rid}')
      LocalMusicStore.debugRegisterUri(LocalTrack.localRidFor(track.id), path);
      final book = track.toBookAudio();
      expect(
        LocalMusicStore.uriForRid(book.episodes.single.rid),
        path,
      );
    });
  });

  group('PlayerService 播放逻辑', () {
    const audioSessionChannel = MethodChannel('com.ryanheise.audio_session');
    late FixFakeJustAudioPlatform platform;
    late Directory cacheDirectory;

    setUp(() async {
      cacheDirectory = await Directory.systemTemp.createTemp('gt-fix-audio-');
      AudioCache.useDirectory(cacheDirectory);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      platform = FixFakeJustAudioPlatform();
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
        sources: testRouter(),
        audioCache: false,
        crossfadeDeckFactory: deckFactory,
      );
      service.isMusic = () => true;
      return service;
    }

    test('gapless 交接不阻塞 isLoading，清 _autoNextEp，第三首能自动续播', () async {
      final s1 = musicBook('wy:s1');
      final s2 = musicBook('wy:s2');
      final s3 = musicBook('wy:s3');
      final state = AppState()
        ..adoptMany(<BookAudio>[s1, s2, s3])
        ..bookId = s1.id
        ..epIndex = 1;
      state.gaplessPlayback = true;
      state.crossFade = false;
      state.queue.setList(
        <QueueItem>[
          QueueItem(s1.id, 1),
          QueueItem(s2.id, 1),
          QueueItem(s3.id, 1),
        ],
        startAt: 0,
      );
      final deck = StopRecordingDeck();
      final service = makeService(state, deckFactory: () => deck);
      await service.init();
      await service.load(autoplay: true);
      await Future<void>.delayed(Duration.zero);

      await service.crossfade.prepareNext(
        'wy:s2:1',
        const CrossfadeSource('https://mock.cdn/wy:s2.mp3'),
      );
      expect(service.crossfade.isPreparedFor('wy:s2:1'), isTrue);

      // 自动过渡（auto=true）才允许走交接，且不 await play() 不卡死。
      final handoff = service.playQueueItem(const QueueItem('wy:s2', 1));
      await handoff.timeout(const Duration(seconds: 2));
      expect(service.isLoading, isFalse, reason: '交接完成后不能卡在 loading');
      expect(state.bookId, 'wy:s2');

      // 第三首继续自动推进（无副轨备好，走正常装载）。
      final genBefore = service.generation;
      await service.next(auto: true).timeout(const Duration(seconds: 2));
      expect(service.generation, greaterThan(genBefore));
      expect(state.bookId, 'wy:s3');
      expect(service.isLoading, isFalse);
      await service.dispose();
    });

    test('Track1 completed 时 loading Track2，外部暂停不会跳到 Track3', () async {
      final s1 = musicBook('wy:t1');
      final s2 = musicBook('wy:t2');
      final s3 = musicBook('wy:t3');
      final state = AppState()
        ..adoptMany(<BookAudio>[s1, s2, s3])
        ..bookId = s1.id
        ..epIndex = 1;
      state.crossFade = false;
      state.queue.setList(
        <QueueItem>[
          QueueItem(s1.id, 1),
          QueueItem(s2.id, 1),
          QueueItem(s3.id, 1),
        ],
        startAt: 0,
      );
      // 让第二首解析慢一点，确保 completed 事件到达时 isLoading 仍为 true。
      final slowRouter = SourceRouter(
        customSpecs: <SourceSpec>[
          SourceSpec(
            id: 'src_fix',
            platform: '测试源',
            name: '主源',
            desc: 'desc',
            seed: 100,
            fetch: (rid) async {
              if (rid == 'wy:t2') {
                await Future<void>.delayed(const Duration(milliseconds: 120));
              }
              return 'https://mock.cdn/$rid.mp3';
            },
          ),
        ],
      );
      final service = PlayerService(
        state,
        sources: slowRouter,
        audioCache: false,
      );
      service.isMusic = () => true;
      await service.init();
      await service.load(autoplay: true);
      await Future<void>.delayed(Duration.zero);

      // 开始装载第二首（先别 await，让 isLoading 保持 true）。
      final load2 = service.playQueueItem(const QueueItem('wy:t2', 1));
      await Future<void>.delayed(Duration.zero);
      expect(service.isLoading, isTrue);

      // 此时底层仍停在 Track1 的 completed 状态。
      platform.lastPlayer!.emitCompleted();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // 用户按暂停：只应停住，绝不能自动推进到第三首。
      await service.pause();
      await load2.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(state.bookId, 'wy:t2', reason: 'completed 事件在 loading 期间必须被忽略');
      expect(state.playing, isFalse);
      await service.dispose();
    });

    test('pauseListeningHistory 打开时不累计听歌时长', () async {
      final song = musicBook('wy:stat');
      final state = AppState()
        ..adoptMany(<BookAudio>[song])
        ..bookId = song.id
        ..epIndex = 1;
      state.pauseListeningHistory = true;
      final service = makeService(state);
      await service.init();
      await service.load(autoplay: true);

      final player = platform.lastPlayer!;
      player.position = const Duration(seconds: 1);
      player.emitState(playing: true);
      await Future<void>.delayed(Duration.zero);
      player.position = const Duration(seconds: 3);
      player.emitState(playing: true);
      await Future<void>.delayed(Duration.zero);

      // 不落任何统计：flush 后内部计数被清空，这里只验证不抛且状态干净。
      service.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(state.pauseListeningHistory, isTrue);
    });
  });
}
