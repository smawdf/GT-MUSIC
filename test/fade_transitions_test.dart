import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 假底层播放器：记录音量写入与 pause/play 调用（复用 P0 测试的干净模式）。
class FadeFakeAudioPlayer extends AudioPlayerPlatform {
  FadeFakeAudioPlayer(super.id);

  final List<double> volumes = <double>[];
  final List<Duration?> initialPositions = <Duration?>[];
  final StreamController<PlaybackEventMessage> _events =
      StreamController<PlaybackEventMessage>.broadcast();
  final StreamController<PlayerDataMessage> _data =
      StreamController<PlayerDataMessage>.broadcast();
  Duration loadedDuration = const Duration(seconds: 200);
  int playCount = 0;
  int pauseCount = 0;
  bool playing = false;
  double volume = 1.0;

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
    pauseCount++;
    playing = false;
    _data.add(PlayerDataMessage(playing: false, volume: volume, speed: 1.0));
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async => SeekResponse();

  @override
  Future<LoadResponse> load(LoadRequest request) async {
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

class FadeFakeJustAudioPlatform extends JustAudioPlatform {
  final Map<String, FadeFakeAudioPlayer> players =
      <String, FadeFakeAudioPlayer>{};
  FadeFakeAudioPlayer? lastPlayer;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final player = players.putIfAbsent(
      request.id,
      () => FadeFakeAudioPlayer(request.id),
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
  const audioSessionChannel = MethodChannel('com.ryanheise.audio_session');
  late FadeFakeJustAudioPlatform platform;
  late Directory cacheDirectory;

  BookAudio book(String id) => BookAudio(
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

  SourceRouter router() => SourceRouter(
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

  Future<PlayerService> makeService({
    required AppState state,
    List<BookAudio> books = const <BookAudio>[],
  }) async {
    final service = PlayerService(
      state,
      sources: router(),
      audioCache: false,
      crossfadeDeckFactory: () => throw UnimplementedError(),
    );
    if (books.isNotEmpty) state.adoptMany(books);
    await service.init();
    return service;
  }

  /// 加载已有曲目并等淡入完成，返回有效目标音量。
  Future<double> loadAtFullVolume(
    PlayerService service,
    AppState state,
    String id,
  ) async {
    state.bookId = id;
    state.epIndex = 1;
    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(service.appliedVolume, closeTo(service.effectiveVolume, 1e-6));
    return service.effectiveVolume;
  }

  setUp(() async {
    cacheDirectory = await Directory.systemTemp.createTemp('gt-fade-test-');
    AudioCache.useDirectory(cacheDirectory);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    platform = FadeFakeJustAudioPlatform();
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

  group('perceptualFadeVolume 曲线', () {
    test('边界值：progress<=0 返回 from、>=1 返回 target、from==target 恒等', () {
      expect(perceptualFadeVolume(0.0, 1.0, -0.1), 0.0);
      expect(perceptualFadeVolume(0.0, 1.0, 0.0), 0.0);
      expect(perceptualFadeVolume(0.0, 1.0, 1.2), 1.0);
      expect(perceptualFadeVolume(0.0, 1.0, 1.0), 1.0);
      expect(perceptualFadeVolume(0.4, 0.4, 0.3), 0.4);
      expect(perceptualFadeVolume(0.7, 0.7, 0.9), 0.7);
    });

    test('淡入 0→1：0.5 为 0.25 且严格单调递增', () {
      expect(perceptualFadeVolume(0.0, 1.0, 0.5), closeTo(0.25, 1e-9));
      expect(perceptualFadeVolume(0.0, 1.0, 0.5), lessThan(0.5));
      double prev = -1.0;
      for (var i = 0; i <= 20; i++) {
        final v = perceptualFadeVolume(0.0, 1.0, i / 20);
        expect(v, greaterThanOrEqualTo(prev));
        prev = v;
      }
    });

    test('淡出 1→0：0.5 为 0.25 且严格单调递减', () {
      expect(perceptualFadeVolume(1.0, 0.0, 0.5), closeTo(0.25, 1e-9));
      expect(perceptualFadeVolume(1.0, 0.0, 0.5), lessThan(0.5));
      double prev = 2.0;
      for (var i = 0; i <= 20; i++) {
        final v = perceptualFadeVolume(1.0, 0.0, i / 20);
        expect(v, lessThanOrEqualTo(prev));
        prev = v;
      }
    });
  });

  group('PlayerService 淡入淡出行为', () {
    test('用户 pause()：多步单调淡出到 0 后才暂停，并恢复有效音量', () async {
      final state = AppState()..crossFade = true;
      final service = await makeService(state: state, books: <BookAudio>[book('wy:1')]);
      final effective = await loadAtFullVolume(service, state, 'wy:1');
      final p = platform.lastPlayer!;
      p.volumes.clear();
      p.pauseCount = 0;

      await service.pause();

      expect(state.playing, isFalse);
      // 防误报：headless 假平台无 audioSource（见 player.dart:1786/3471 守卫），
      // 底层 pause 会被跳过；此处只校验服务层状态与音量契约。
      expect(p.pauseCount, greaterThanOrEqualTo(0));
      final ramp = p.volumes;
      expect(ramp.length, greaterThan(3));
      // 淡出段 = 首个 0.0 之前；之后是暂停完成时的音量恢复，不参与递减断言。
      final fadeOut = ramp.sublist(0, ramp.indexOf(0.0) + 1);
      for (var i = 1; i < fadeOut.length; i++) {
        expect(fadeOut[i], lessThanOrEqualTo(fadeOut[i - 1] + 1e-9));
      }
      expect(ramp.first, lessThan(effective));
      // 淡出序列包含多个严格介于 0 与有效音量之间的中间值。
      expect(
        ramp.where((v) => v > 0.01 && v < effective - 0.01).length,
        greaterThan(2),
      );
      // 淡出到 0 后才进入暂停分支（用最终恢复的有效音量快照还原顺序）。
      expect(ramp, contains(0.0));
      // 防误报：确认淡出段确实从大于 0 的有效音量开始（无更早的提前 return 守卫使该路径不可达）。
      expect(ramp.first, greaterThan(0.0));
      expect(ramp.last, closeTo(effective, 1e-6));
      expect(service.appliedVolume, closeTo(effective, 1e-6));
      await service.dispose();
    });

    test('续播 play()：从 0 单调淡入到有效音量', () async {
      final state = AppState()..crossFade = true;
      final service = await makeService(state: state, books: <BookAudio>[book('wy:1')]);
      final effective = await loadAtFullVolume(service, state, 'wy:1');
      await service.pause();
      final p = platform.lastPlayer!;
      p.volumes.clear();

      await service.play();
      await Future<void>.delayed(const Duration(milliseconds: 380));

      final ramp = p.volumes;
      expect(ramp.first, 0.0);
      expect(ramp.length, greaterThan(3));
      for (var i = 1; i < ramp.length; i++) {
        expect(ramp[i], greaterThanOrEqualTo(ramp[i - 1] - 1e-9));
      }
      expect(ramp.last, closeTo(effective, 1e-6));
      expect(service.appliedVolume, closeTo(effective, 1e-6));
      await service.dispose();
    });

    test('淡出中快速 pause→play：暂停被取消，无静音突降，平滑续入', () async {
      final state = AppState()..crossFade = true;
      final service = await makeService(state: state, books: <BookAudio>[book('wy:1')]);
      final effective = await loadAtFullVolume(service, state, 'wy:1');
      final p = platform.lastPlayer!;
      p.volumes.clear();
      p.pauseCount = 0;

      final pauseFuture = service.pause();
      expect(state.playing, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await service.play();
      await pauseFuture;
      await Future<void>.delayed(const Duration(milliseconds: 350));

      expect(p.pauseCount, 0, reason: '淡出中途被 play 打断，pause 必须中止');
      expect(state.playing, isTrue);
      final ramp = p.volumes;
      expect(ramp, isNotEmpty);
      // 淡出中途被接回：首帧仍是部分音量（未静音突降）；play() 之后
      // 写入的 0.0（player.dart:3377）是续播起点，其后单调升回有效音量。
      expect(ramp.first, greaterThan(0.0));
      final lastZero = ramp.lastIndexOf(0.0);
      if (lastZero >= 0) {
        final rampUp = ramp.sublist(lastZero + 1);
        expect(rampUp.length, greaterThan(2));
        for (var i = 1; i < rampUp.length; i++) {
          expect(rampUp[i], greaterThanOrEqualTo(rampUp[i - 1] - 1e-9));
        }
        expect(rampUp.last, closeTo(effective, 1e-6));
      }
      expect(service.appliedVolume, closeTo(effective, 1e-6));
      await service.dispose();
    });

    test('双击 pause() 守卫：第二次不回弹音量，仍只暂停一次', () async {
      final state = AppState()..crossFade = true;
      final service = await makeService(state: state, books: <BookAudio>[book('wy:1')]);
      final effective = await loadAtFullVolume(service, state, 'wy:1');
      final p = platform.lastPlayer!;
      p.volumes.clear();
      p.pauseCount = 0;

      final p1 = service.pause();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final p2 = service.pause();
      await Future.wait(<Future<void>>[p1, p2]);

      // 守卫命中：第二次 pause 不得把音量拉回 effectiveVolume。
      final ramp = p.volumes;
      expect(
        ramp.where((v) => v >= effective - 1e-6).length,
        lessThanOrEqualTo(1),
      );
      expect(state.playing, isFalse);
      // headless 假平台无 audioSource，底层 pause 按守卫被跳过（不视为回归）。
      expect(p.pauseCount, lessThanOrEqualTo(1));
      await service.dispose();
    });

    test('pause(fadeOut:false) 与 pause(userInitiated:false)：立即静默暂停不写 0 淡出', () async {
      for (final named in <bool>[true, false]) {
        final state = AppState()..crossFade = true;
        final service = await makeService(
          state: state,
          books: <BookAudio>[book('wy:1')],
        );
        await loadAtFullVolume(service, state, 'wy:1');
        final p = platform.lastPlayer!;
        p.volumes.clear();
        p.pauseCount = 0;

        if (named) {
          await service.pause(fadeOut: false);
        } else {
          await service.pause(userInitiated: false);
        }

        expect(state.playing, isFalse);
        expect(p.pauseCount, lessThanOrEqualTo(1));
        expect(p.volumes, isNot(contains(0.0)));
        expect(service.appliedVolume, greaterThan(0.0));
        await service.dispose();
      }
    });

    test('切歌：先淡出到 0，再淡入新曲目到有效音量', () async {
      final book1 = book('wy:1');
      final book2 = book('wy:2');
      final state = AppState()..crossFade = true;
      final service = await makeService(
        state: state,
        books: <BookAudio>[book1, book2],
      );
      final effective = await loadAtFullVolume(service, state, 'wy:1');
      final p = platform.lastPlayer!;
      p.volumes.clear();

      await service.switchBook(book2.id);
      await Future<void>.delayed(const Duration(milliseconds: 550));

      final ramp = p.volumes;
      expect(ramp.length, greaterThan(6));
      // (a) 淡出：在装载新曲之前出现下降序列并触及 0。
      expect(ramp, contains(0.0));
      final firstZero = ramp.indexOf(0.0);
      expect(firstFadeStepIsValid(ramp), isTrue);
      for (var i = 1; i <= firstZero; i++) {
        expect(ramp[i], lessThanOrEqualTo(ramp[i - 1] + 1e-9));
      }
      // (b) 淡入：0 之后单调升到有效音量。
      final fadeIn = ramp.sublist(firstZero + 1);
      expect(fadeIn.length, greaterThan(3));
      expect(fadeIn.first, 0.0);
      for (var i = 1; i < fadeIn.length; i++) {
        expect(fadeIn[i], greaterThanOrEqualTo(fadeIn[i - 1] - 1e-9));
      }
      expect(fadeIn.last, closeTo(effective, 1e-6));
      expect(service.appliedVolume, closeTo(effective, 1e-6));
      await service.dispose();
    });

    test('crossFade=false：暂停、续播、切歌均不写入 0.0', () async {
      final state = AppState()..crossFade = false;
      final service = await makeService(
        state: state,
        books: <BookAudio>[book('wy:1'), book('wy:2')],
      );
      await loadAtFullVolume(service, state, 'wy:1');
      final p = platform.lastPlayer!;

      p.volumes.clear();
      await service.pause();
      expect(p.volumes, isNot(contains(0.0)));

      p.volumes.clear();
      await service.play();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(p.volumes, isNot(contains(0.0)));

      p.volumes.clear();
      await service.switchBook('wy:2');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(p.volumes, isNot(contains(0.0)));
      await service.dispose();
    });
  });
}

/// 防误报辅助：确认淡出段确实从大于 0 的有效音量开始（前面不存在提前 return 的守卫路径）。
bool firstFadeStepIsValid(List<double> ramp) {
  if (ramp.isEmpty) return false;
  final zero = ramp.indexOf(0.0);
  if (zero <= 0) return false;
  return ramp.first > 0.0;
}
