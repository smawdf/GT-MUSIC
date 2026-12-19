import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/audio_crossfade.dart';
import 'package:gt_listen/audio_eq.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 最小假副轨：只记录「装载了什么 / 播放到哪」，便于断言交接用的是真实 URL。
class P0FakeDeck implements CrossfadeDeck {
  P0FakeDeck({this.startPosition = const Duration(seconds: 2)});

  final Duration startPosition;
  final List<double> volumes = <double>[];
  String? preparedUrl;
  Map<String, String>? preparedHeaders;
  int playCount = 0;
  int stopCount = 0;
  final prepared = <String>[];
  Completer<void>? holdPrepare;
  final prepareStarted = Completer<void>();
  @override
  bool playing = false;

  @override
  Duration get position => playing ? startPosition : Duration.zero;

  @override
  Duration? get duration => const Duration(seconds: 200);

  @override
  Future<void> prepare(String url, [Map<String, String>? headers]) async {
    prepared.add(url);
    if (!prepareStarted.isCompleted) prepareStarted.complete();
    if (holdPrepare != null) await holdPrepare!.future;
    preparedUrl = url;
    preparedHeaders = headers;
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

/// 只实现本任务用到的 just_audio 平台方法；其余保持 no-op。
class P0FakeAudioPlayer extends AudioPlayerPlatform {
  P0FakeAudioPlayer(super.id);

  final List<double> volumes = <double>[];
  final List<Duration?> initialPositions = <Duration?>[];
  final List<Uri?> loadedUris = <Uri?>[];
  final List<Map<String, String>?> loadedHeaders = <Map<String, String>?>[];
  final StreamController<PlaybackEventMessage> _events =
      StreamController<PlaybackEventMessage>.broadcast();
  final StreamController<PlayerDataMessage> _data =
      StreamController<PlayerDataMessage>.broadcast();
  Duration loadedDuration = const Duration(seconds: 200);
  int playCount = 0;
  bool playing = false;
  double volume = 1.0;
  Duration? seekPosition;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  @override
  Stream<PlayerDataMessage> get playerDataMessageStream => _data.stream;

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async {
    volume = request.volume;
    volumes.add(request.volume);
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
  Future<SeekResponse> seek(SeekRequest request) async {
    seekPosition = request.position;
    return SeekResponse();
  }

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    final playlist = request.audioSourceMessage as ConcatenatingAudioSourceMessage;
    final source = playlist.children.isEmpty ? null : playlist.children.first;
    if (source is UriAudioSourceMessage) {
      loadedUris.add(Uri.tryParse(source.uri));
      loadedHeaders.add(
        source.headers == null || source.headers!.isEmpty ? null : source.headers,
      );
    }
    initialPositions.add(request.initialPosition);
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

class P0FakeJustAudioPlatform extends JustAudioPlatform {
  final Map<String, P0FakeAudioPlayer> players = <String, P0FakeAudioPlayer>{};
  P0FakeAudioPlayer? lastPlayer;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final player = players.putIfAbsent(
      request.id,
      () => P0FakeAudioPlayer(request.id),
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SoundCheckSourceKind', () {
    test('平台前缀 / 单字母兼容写法识别正确', () {
      for (final rid in <String>['wy:1', 'qq:abc', 'kg:h:a', 'kw:1', 'mg:c:p']) {
        expect(soundCheckSourceOf(rid), SoundCheckSourceKind.music, reason: rid);
      }
      for (final rid in <String>['w123', 'n1', 'g2', 'u3', 'm4']) {
        expect(soundCheckSourceOf(rid), SoundCheckSourceKind.music, reason: rid);
      }
      expect(soundCheckSourceOf('bili:BV1:2'), SoundCheckSourceKind.bili);
      expect(soundCheckSourceOf('v123'), SoundCheckSourceKind.bili);
      for (final rid in <String>[
        'q:9',
        't78:1',
        'kwts123',
        '123:456',
        '38545692',
        'e9',
        'k1',
        't2',
        'q3',
        'x4',
      ]) {
        expect(soundCheckSourceOf(rid), SoundCheckSourceKind.spoken, reason: rid);
      }
      expect(soundCheckSourceOf('local:x'), SoundCheckSourceKind.local);
      expect(soundCheckSourceOf('file:///tmp/a.mp3'), SoundCheckSourceKind.local);
      expect(soundCheckSourceOf('content://media/1'), SoundCheckSourceKind.local);
      expect(soundCheckSourceOf('??'), SoundCheckSourceKind.unknown);
    });

    test('冒号前缀优先于单字母兼容：qq / kg / kw 不再被误判', () {
      expect(soundCheckSourceOf('qq:abc'), SoundCheckSourceKind.music);
      expect(soundCheckSourceOf('kg:h:a'), SoundCheckSourceKind.music);
      expect(soundCheckSourceOf('kw:1'), SoundCheckSourceKind.music);
    });
  });

  group('soundCheckGain 前缀系数', () {
    test('三家音乐平台同系数，B 站比音乐衰减更多', () {
      expect(soundCheckGain(enabled: true, rid: 'qq:1'), 0.94);
      expect(soundCheckGain(enabled: true, rid: 'kg:1'), 0.94);
      expect(soundCheckGain(enabled: true, rid: 'wy:1'), 0.94);
      expect(soundCheckGain(enabled: true, rid: 'q:9'), 0.88);
      expect(
        soundCheckGain(enabled: true, rid: 'bili:BV1:2'),
        lessThan(soundCheckGain(enabled: true, rid: 'wy:1')),
      );
      expect(soundCheckGain(enabled: true, rid: 'bili:BV1:2'), 0.82);
      expect(soundCheckGain(enabled: true, rid: 'local:x'), 0.92);
      expect(soundCheckGain(enabled: true, rid: '??'), 0.90);
      expect(soundCheckGain(enabled: false, rid: 'bili:BV1:2'), 1.0);
    });
  });

  group('shouldApplyIntroOutroSkip', () {
    test('仅评书/有声内容与多 P B 站合集允许跳过片头片尾', () {
      bool skip(String rid, int total) =>
          shouldApplyIntroOutroSkip(rid: rid, totalEpisodes: total);

      expect(skip('wy:1', 1), isFalse);
      expect(skip('qq:1', 1), isFalse);
      expect(skip('bili:BV1:1', 1), isFalse);
      expect(skip('bili:BV1:1', 3), isTrue);
      expect(skip('123:456', 3), isTrue);
      expect(skip('38545692', 3), isTrue);
      expect(skip('q:9', 3), isTrue);
      expect(skip('v123', 3), isTrue);
      expect(skip('v123', 1), isFalse);
      expect(skip('local:x', 3), isFalse);
    });
  });

  group('CrossfadeController 代号链', () {
    test('cancel 之后 prepareNext 仍能生效', () async {
      final deck = P0FakeDeck();
      final controller = CrossfadeController(deckFactory: () => deck);
      controller.cancel();
      controller.prepareNext('next', const CrossfadeSource('https://x/next.mp3'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.isPreparedFor('next'), isTrue);
      await controller.dispose();
    });

    test('连续两次 prepare 只有最新一次生效', () async {
      final deck = P0FakeDeck();
      final controller = CrossfadeController(deckFactory: () => deck);
      controller.prepareNext('old', const CrossfadeSource('https://x/old.mp3'));
      controller.prepareNext('new', const CrossfadeSource('https://x/new.mp3'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.isPreparedFor('old'), isFalse);
      expect(controller.isPreparedFor('new'), isTrue);
      expect(deck.preparedUrl, 'https://x/new.mp3');
      await controller.dispose();
    });

    for (final cancel in [false, true]) {
      test('副轨装载中换歌，取消=$cancel，旧 URL 不覆盖新歌且同曲共享请求', () async {
        final gate = Completer<void>();
        final deck = P0FakeDeck()..holdPrepare = gate;
        final controller = CrossfadeController(deckFactory: () => deck);
        addTearDown(controller.dispose);
        final old = controller.prepareNext('old', const CrossfadeSource('old'));
        await deck.prepareStarted.future;
        if (cancel) controller.cancel();
        deck.holdPrepare = null;
        final next = controller.prepareNext('new', const CrossfadeSource('new'));
        final duplicate = controller.prepareNext('new', const CrossfadeSource('new'));
        await Future<void>.delayed(Duration.zero);
        expect(controller.isPrepared, isFalse);
        gate.complete();
        await Future.wait([old, next, duplicate]);
        expect(deck.prepared, ['old', 'new']);
        expect(deck.preparedUrl, 'new');
        expect(controller.isPreparedFor('new'), isTrue);
      });
    }

    test('startCrossfade 之后 prepareNext 仍可用', () async {
      final deck = P0FakeDeck();
      final controller = CrossfadeController(deckFactory: () => deck);
      controller.prepareNext('first', const CrossfadeSource('https://x/1.mp3'));
      await Future<void>.delayed(Duration.zero);
      var completed = 0;
      controller.startCrossfade(
        targetVolume: 1.0,
        duration: const Duration(milliseconds: 100),
        onOutgoingVolume: (_) {},
        onComplete: () => completed++,
      );
      await Future<void>.delayed(const Duration(milliseconds: 130));
      expect(completed, 1);

      controller.prepareNext('second', const CrossfadeSource('https://x/2.mp3'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.isPreparedFor('second'), isTrue);
      expect(deck.preparedUrl, 'https://x/2.mp3');
      await controller.dispose();
    });

    test('prepare 之后 cancel 不会让旧回调把副轨重新标记为 prepared', () async {
      final deck = P0FakeDeck();
      final controller = CrossfadeController(deckFactory: () => deck);
      controller.prepareNext('old', const CrossfadeSource('https://x/old.mp3'));
      controller.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(controller.isPrepared, isFalse);
      await controller.dispose();
    });
  });

  group('PlayerService P0 集成', () {
    const audioSessionChannel = MethodChannel('com.ryanheise.audio_session');
    late P0FakeJustAudioPlatform platform;
    late Directory cacheDirectory;

    setUp(() async {
      cacheDirectory = await Directory.systemTemp.createTemp('gt-p0-audio-');
      AudioCache.useDirectory(cacheDirectory);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      platform = P0FakeJustAudioPlatform();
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

    SourceRouter testRouter() => SourceRouter(
          customSpecs: <SourceSpec>[
            SourceSpec(
              id: 'src_test',
              platform: '测试源',
              name: '主源',
              desc: 'desc',
              seed: 100,
              fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
            ),
          ],
        );

    test('debugRampTargets 全是 volume × gain，平板上只乘一次', () async {
      final state = AppState();
      final book = musicBook('wy:1');
      state.adoptMany(<BookAudio>[book]);
      state.bookId = book.id;
      state.epIndex = 1;
      state.crossFade = true;
      state.soundCheck = true;
      state.volume = 0.8;

      final deck = P0FakeDeck();
      final service = PlayerService(
        state,
        sources: testRouter(),
        audioCache: false,
        crossfadeDeckFactory: () => deck,
      );
      await service.init();
      await service.load(autoplay: true);
      // 先暂停取消淡入，再点播放触发 300ms 淡入（load 里的 480ms 是异步的）。
      await service.pause();
      await service.play();
      // 直接调用一次斜坡并等它走完；这是实际音量链路的观测点。
      await service.rampVolumeForTest(service.effectiveVolume, ms: 80);

      // 一次增益：目标 = 0.8 × 0.94，不是 0.8 × 0.94²。
      final expected = 0.8 * soundCheckGain(enabled: true, rid: 'wy:1');
      // 没有斜坡时也要断言有效音量恰好乘一次 gain；
      // 若曾走斜坡，每个 target 都必须是同一个「一次性」结果。
      for (final target in service.debugRampTargets) {
        expect(target, closeTo(expected, 1e-6));
      }
      expect(service.effectiveVolume, closeTo(expected, 1e-6));
      expect(service.appliedVolume, closeTo(expected, 1e-6));
      expect(platform.lastPlayer?.volumes.last, closeTo(expected, 1e-6));

      await service.dispose();
    });

    test('gapless 命中副轨：用真实 URL / headers 重建主轨并停掉副轨', () async {
      // just_audio 内部的 play() Future 在真实播放器上要到 pause/dispose 才完成，
      // 这里假平台立即返回；测试超时保护用于暴露任何漏掉的 await。

      final state = AppState();
      final current = musicBook('rid_1');
      final next = musicBook('rid_2');
      state.adoptMany(<BookAudio>[current, next]);
      state.bookId = current.id;
      state.epIndex = 1;
      state.crossFade = false;
      state.gaplessPlayback = true;
      state.queue.setList(<QueueItem>[
        const QueueItem('rid_1', 1),
        const QueueItem('rid_2', 1),
      ], startAt: 0);

      final deck = P0FakeDeck();
      final service = PlayerService(
        state,
        sources: testRouter(),
        audioCache: false,
        crossfadeDeckFactory: () => deck,
      );
      service.isMusic = () => true;
      await service.init();
      await service.load(autoplay: true);
      await Future<void>.delayed(Duration.zero);
      expect(platform.lastPlayer, isNotNull, reason: '主播放器未初始化');
      expect(
        platform.lastPlayer!.loadedUris.length,
        greaterThanOrEqualTo(1),
        reason: '主播放器未装载当前曲目；lastError=${service.lastError}',
      );

      final target = const QueueItem('rid_2', 1);
      const sourceUrl = 'https://mock.cdn/rid_2.mp3';
      const headers = <String, String>{};
      service.crossfade.prepareNext(
        'rid_2:1',
        CrossfadeSource(sourceUrl, headers: headers),
      );
      await Future<void>.delayed(Duration.zero);
      expect(service.crossfade.isPreparedFor('rid_2:1'), isTrue);

      final handoff = service.playQueueItem(target);
      for (var i = 0; i < 20 && platform.lastPlayer!.loadedUris.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        platform.lastPlayer!.loadedUris.length,
        greaterThanOrEqualTo(2),
        reason: 'positions=${platform.lastPlayer!.initialPositions}',
      );
      await handoff;

      // 交接用真实 URL，绝不把 ep.rid 当 URL 解析。
      final player = platform.lastPlayer!;
      // 主轨重建是最后一次 load；headers 是可选字段，平台消息里空映射即省略。
      final handoffIndex = player.loadedUris.lastIndexOf(Uri.parse(sourceUrl));
      expect(handoffIndex, greaterThanOrEqualTo(1));
      expect(player.loadedHeaders[handoffIndex], isNull);
      expect(player.playCount, greaterThan(0));
      expect(deck.playing, isFalse);
      expect(deck.stopCount, greaterThanOrEqualTo(1));
      expect(state.bookId, 'rid_2');
      expect(state.playing, isTrue);

      await service.dispose();
    });

    test('片头跳过守卫：音乐 / 单 P B 站不 seek，有声书仍 seek 15s', () async {
      Future<Duration?> loadSeek(String rid, bool spoken) async {
        final state = AppState();
        final book = BookAudio(
          id: rid,
          albumId: rid.hashCode,
          title: rid,
          artist: '作者',
          cover: '',
          palette: CoverPalette.fallback,
          total: spoken ? 3 : 1,
          episodes: <Episode>[
            Episode(index: 1, rid: rid, name: '第1回', duration: 1200),
          ],
        );
        state.adoptMany(<BookAudio>[book]);
        state.bookId = rid;
        state.epIndex = 1;
        state.markSkipIntro(true);
        state.crossFade = false;

        final service = PlayerService(
          state,
          sources: testRouter(),
          audioCache: false,
        );
        await service.init();
        await service.load(autoplay: true);
        final seek = platform.lastPlayer?.seekPosition;
        await service.dispose();
        return seek;
      }

      // 假平台的初始时长够长，守卫会决定是否跳片头。
      expect(await loadSeek('wy:1', false), isNull);
      expect(await loadSeek('bili:BV1:1', false), isNull);
      expect(await loadSeek('123:456', true), const Duration(seconds: 15));
    });
  });
}
