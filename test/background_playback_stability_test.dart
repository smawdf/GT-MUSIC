// 后台播放稳定性回归：A1/A2/A3 + C/D/B 六项修复的行为锁定。
// 沿用 player_regressions_test.dart 的 harness（FakeEngine + SourceRouter +
// 短 stallWindow + debugEmitPlayerError），并加一个记账 stop/pause/dispose 的
// fake 平台；不触碰生产代码。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/audio_crossfade.dart';
import 'package:gt_listen/core/anim_scope.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/smart_failover.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';

import 'lx_fake_engine.dart';

const _channel = MethodChannel('com.ryanheise.audio_session');
const _script = LxScript(id: 's1', name: '测试脚本', raw: '', enabled: true);
const _rid = 'wy:186016';
const _url1 = 'http://cdn.test/wy/v1.mp3';
const _url2 = 'http://cdn.test/wy/v2.mp3';

/// 记账 stop/pause/dispose，支持按 URL 抛 403 的 fake 平台。
class StabilityPlatform extends JustAudioPlatform {
  final Map<String, String> errorsByUrl = <String, String>{};
  StabilityPlayer? last;
  int disposeCalls = 0;
  Duration playDelay = Duration.zero;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final p = StabilityPlayer(request.id, this);
    last = p; // 重建后指向新实例（A3/C 用它断言实例没被换掉）。
    return p;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest request) async {
    disposeCalls++;
    return DisposePlayerResponse();
  }

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async =>
      DisposeAllPlayersResponse();
}

/// 最小假副轨，用于 B 用例的 crossfade handoff。
class StabilityDeck implements CrossfadeDeck {
  int stopCount = 0;
  bool _playing = false;

  @override
  Future<void> prepare(String url, [Map<String, String>? headers]) async =>
      _playing = false;
  @override
  Future<void> setVolume(double v) async {}
  @override
  Future<void> play() async => _playing = true;
  @override
  Future<void> pause() async => _playing = false;
  @override
  Future<void> stop() async {
    stopCount++;
    _playing = false;
  }
  @override
  Future<void> dispose() async => _playing = false;
  @override
  Duration get position => _playing ? const Duration(seconds: 2) : Duration.zero;
  @override
  Duration? get duration => const Duration(seconds: 200);
  @override
  bool get playing => _playing;
}

class StabilityPlayer extends AudioPlayerPlatform {
  StabilityPlayer(super.id, this.platform);
  final StabilityPlatform platform;
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  final _data = StreamController<PlayerDataMessage>.broadcast();

  bool playing = false;
  String? loadedUri;
  int pauseCount = 0;
  Duration playDelay = Duration.zero;
  bool _frozen = false;
  DateTime _frozenAt = DateTime.fromMillisecondsSinceEpoch(0);
  Completer<PlayResponse>? _play;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;
  @override
  Stream<PlayerDataMessage> get playerDataMessageStream => _data.stream;

  /// 冻结时钟：正常播放位置随真实时间前进，停滞用例用它制造「位置不动」。
  void freeze() {
    _frozen = true;
    _frozenAt = DateTime.now();
  }

  void emitReady(Duration position, {bool buffering = false}) {
    final now = _frozen ? _frozenAt : DateTime.now();
    _events.add(
      PlaybackEventMessage(
        processingState: buffering
            ? ProcessingStateMessage.buffering
            : ProcessingStateMessage.ready,
        updatePosition: position,
        updateTime: now,
        bufferedPosition: position,
        duration: const Duration(seconds: 299),
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
  }

  void emitPlaying(bool value) {
    playing = value;
    _data.add(PlayerDataMessage(playing: value, volume: 1.0, speed: 1.0));
  }

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    // just_audio 的 AudioSource.uri() 直接发 UriAudioSourceMessage；只有
    // setUrl 源码等才是 ConcatenatingAudioSourceMessage，fake 平台两者都要收。
    final message = request.audioSourceMessage;
    final src = message is UriAudioSourceMessage
        ? message
        : message is ConcatenatingAudioSourceMessage && message.children.isNotEmpty
            ? message.children.first
            : null;
    if (src is! UriAudioSourceMessage) return LoadResponse(duration: null);
    final err = platform.errorsByUrl[src.uri];
    if (err != null) throw PlatformException(code: '403', message: err);
    loadedUri = src.uri;
    emitReady(Duration.zero);
    return LoadResponse(duration: const Duration(seconds: 299));
  }

  @override
  Future<PlayResponse> play(PlayRequest request) {
    if (_play != null && !_play!.isCompleted) return _play!.future;
    final delay = playDelay > Duration.zero ? playDelay : platform.playDelay;
    playing = true;
    if (delay == Duration.zero) emitPlaying(true);
    _play = Completer<PlayResponse>();
    if (delay > Duration.zero) {
      unawaited(Future<void>.delayed(delay, () {
        if (!_play!.isCompleted) emitPlaying(true);
      }));
    }
    return _play!.future;
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    pauseCount++;
    playing = false;
    if (_play != null && !_play!.isCompleted) _play!.complete(PlayResponse());
    emitPlaying(false);
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    emitReady(request.position ?? Duration.zero);
    return SeekResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();

  // 这些转发方法生产链路会调用；返回合法响应，避免因 UnimplementedError
  // 把装载/交接引到错误的失败分支。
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
  Future<SetPreferredPeakBitRateResponse> setPreferredPeakBitRate(
    SetPreferredPeakBitRateRequest request,
  ) async => SetPreferredPeakBitRateResponse();
  @override
  Future<SetAllowsExternalPlaybackResponse> setAllowsExternalPlayback(
    SetAllowsExternalPlaybackRequest request,
  ) async => SetAllowsExternalPlaybackResponse();
  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
    SetAndroidAudioAttributesRequest request,
  ) async => SetAndroidAudioAttributesResponse();

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    if (_play != null && !_play!.isCompleted) _play!.complete(PlayResponse());
    await _events.close();
    await _data.close();
    return DisposeResponse();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StabilityPlatform platform;
  late Directory root;
  late FakeEngine engine;
  late List<String> scriptCalls;
  late LxSourceHub hub;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    platform = StabilityPlatform();
    JustAudioPlatform.instance = platform;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (c) async => true);
    root = await Directory.systemTemp.createTemp('bg-stability-');
    AudioCache.useDirectory(root);
    scriptCalls = <String>[];
    appInForeground.value = true;
  });

  tearDown(() async {
    AudioCache.useDirectory(null);
    if (await root.exists()) await root.delete(recursive: true);
    appInForeground.value = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  AppState stateWith() {
    final s = AppState();
    s.db['b1'] = BookAudio(
      id: 'b1',
      title: '测试专辑',
      artist: '测试歌手',
      albumId: 1,
      cover: '',
      palette: CoverPalette.fallback,
      total: 1,
      episodes: [
        Episode(index: 1, rid: _rid, name: '第一回', duration: 299),
      ],
    );
    s.bookId = 'b1';
    s.epIndex = 1;
    s.crossFade = false;
    s.smartFailover = SmartFailoverConfig.defaults;
    s.lxScripts = <LxScript>[_script];
    return s;
  }

  /// 用真实 PlayerService.smartResolver + FakeEngine（engineFactory 注入）：
  /// 缓存是 production 的那张 SmartResultCache，invalidateHit 才真正生效。
  PlayerService makeService(
    AppState state, {
    CrossfadeDeck Function()? crossfadeDeckFactory,
  }) {
    hub = LxSourceHub(
      scripts: <LxScript>[_script],
      engineFactory: (onMessage) {
        var resolveCalls = 0;
        engine = FakeEngine(
          sources: const <String, Object?>{
            'wy': <String, Object?>{
              'actions': <String>['musicUrl'],
              'qualitys': <String>['128k'],
            },
          },
        );
        engine.onMessage = (m) {
          if (m['action'] == 'response' && m['data'] is Map) {
            final data = Map<String, Object?>.from(m['data'] as Map);
            final r = data['result'];
            if (r is Map && r['data'] is Map) {
              // 只有 musicUrl 的直链响应被改写；记录一次「新鲜解析」。
              final track = Map<String, Object?>.from(r['data'] as Map);
              final idx = resolveCalls < 2 ? resolveCalls : 1;
              resolveCalls++;
              scriptCalls.add('resolve#$idx');
              track['url'] = idx == 0 ? _url1 : _url2;
              data['result'] = <String, Object?>{...r, 'data': track};
              onMessage(<String, Object?>{...m, 'data': data});
              return;
            }
          }
          onMessage(m);
        };
        return engine;
      },
      preload: '// preload',
    );
    final router = SourceRouter(
      customSpecs: <SourceSpec>[
        SourceSpec(
          id: 'fixture',
          platform: 'wy',
          name: 'fixture',
          desc: '',
          seed: 1,
          fetch: (rid) async => _url1,
        ),
      ],
    );
    final svc = PlayerService(
      state,
      sources: router,
      audioCache: false,
      lxHub: hub,
      crossfadeDeckFactory: crossfadeDeckFactory,
    );
    svc.isMusic = () => true;
    svc.crossSourceEnabled = false;
    addTearDown(svc.dispose);
    return svc;
  }

  Future<void> settle([int ms = 140]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  test('A1: 中途断流失效缓存，fresh resolve 得到 URL#2 并续播', () async {
    final state = stateWith();
    final svc = makeService(state);
    await svc.init();
    svc.stallWindow = const Duration(seconds: 30);
    await svc.load(autoplay: true);
    await settle();
    expect(scriptCalls, hasLength(1));
    expect(platform.last!.loadedUri, _url1);
    final first = platform.last;

    // 防护检查：_onPlayerError 的 abort/isLoading 早退在前（player.dart
    // 2215-2224），此处非装载态、code 403，之后才 invalidateHit + reload。
    svc.debugEmitPlayerError(PlayerException(403, 'Connection reset', 0));
    await settle(220);

    expect(scriptCalls, hasLength(2), reason: '缓存已失效，重新解析');
    expect(platform.last!.loadedUri, _url2);
    expect(identical(platform.last, first), isTrue);
    expect(state.playing, isTrue);
    expect(svc.lastError, isNull);
    expect(state.eventLog.join('|'), contains('换源重载'));
  });

  test('A2: 缓存 URL#1 setSource 403 后同轮失效并重试 URL#2', () async {
    final state = stateWith();
    final svc = makeService(state);
    await svc.init();
    // 先成功装一遍，把 URL#1 写进生产 SmartResultCache。
    await svc.load(autoplay: true);
    await settle();
    expect(scriptCalls, hasLength(1));
    expect(platform.last!.loadedUri, _url1);

    // 服务端把已缓存的直链变成 403；第二次 load 必须吃一次缓存 → 失效 →
    // 同一轮解析到 URL#2，绝不能用 false 的 reusedCache 直接放弃。
    platform.errorsByUrl[_url1] = '403 cached';
    await svc.load(autoplay: true);
    await settle(260);

    expect(scriptCalls, hasLength(2), reason: '缓存 403 后同轮新鲜解析');
    expect(platform.last!.loadedUri, _url2);
    expect(state.playing, isTrue);
    expect(svc.lastError, isNull);
    expect(state.eventLog.join('|'), isNot(contains('放弃：')));
  });

  test('A3: 后台 buffering 停滞第3 tick 换源重载且不重建', () async {
    appInForeground.value = false;
    final state = stateWith();
    final svc = makeService(state);
    await svc.init();
    svc.stallWindow = const Duration(milliseconds: 120);
    await svc.load(autoplay: true);
    await settle(20);
    final player = platform.last!;
    player.emitPlaying(true);
    player.freeze();
    state.eventLog.clear();

    player.emitReady(Duration.zero, buffering: true);
    await settle(130);
    expect(scriptCalls, hasLength(1), reason: '第1 tick 不重载');
    expect(state.eventLog.join('|'), isNot(contains('换源重载')));

    await settle(120);
    expect(scriptCalls, hasLength(1), reason: '第2 tick 仍不重载');
    expect(state.eventLog.join('|'), isNot(contains('换源重载')));

    await settle(200);
    expect(scriptCalls, hasLength(2), reason: '第3 tick 新鲜解析');
    expect(state.eventLog.join('|'), contains('换源重载'));
    expect(platform.last!.loadedUri, _url2, reason: '不复用 URL#1');
    expect(identical(platform.last, player), isTrue, reason: '同一播放器');
    expect(platform.disposeCalls, 0);
  });

  test('C: 后台 ready 停滞第2 tick 重载而非重建/dispose', () async {
    appInForeground.value = false;
    final state = stateWith();
    final svc = makeService(state);
    await svc.init();
    svc.stallWindow = const Duration(milliseconds: 120);
    await svc.load(autoplay: true);
    await settle(20);
    final player = platform.last!;
    player.emitPlaying(true);
    player.freeze();
    state.eventLog.clear();

    player.emitReady(Duration.zero);
    await settle(130);
    expect(scriptCalls, hasLength(1), reason: '第1 tick 放过');
    expect(state.eventLog.join('|'), isNot(contains('后台播放停滞')));

    await settle(200);
    expect(state.eventLog.join('|'), contains('后台播放停滞'));
    expect(scriptCalls, hasLength(2), reason: '第2 tick 换源重载');
    expect(identical(platform.last, player), isTrue, reason: '没有重建');
    expect(platform.disposeCalls, 0);
    expect(state.playing, isTrue);
  });

  test('D: 后台起播前 playing=false 不算外部暂停', () async {
    appInForeground.value = false;
    platform.playDelay = const Duration(milliseconds: 900);
    final state = stateWith();
    final svc = makeService(state);
    await svc.init();
    // 让 play() 延迟上报 playing=true，模拟后台起播前的真机通道：
    // 此刻 PlayerDataMessage(playing:false) 先到，前台 600ms / 后台 2500ms
    // 的判断不能被它误认成「用户从通知按了暂停」。
    await svc.load(autoplay: true);
    platform.last!.emitPlaying(false);
    final before = svc.foreignPlayCount;
    await settle(820);
    expect(state.eventLog.join('|'), isNot(contains('外部暂停')));
    expect(svc.foreignPlayCount, before);

    await settle(350);
    expect(state.playing, isTrue);
    expect(svc.foreignPlayCount, before);
    expect(svc.lastError, isNull);
  });

  test('B: 交叉淡入淡出交接 pause 主播放器而非 stop', () async {
    final state = stateWith();
    final deck = StabilityDeck();
    final svc = makeService(state, crossfadeDeckFactory: () => deck);
    await svc.init();
    state.crossFade = true;
    state.crossFadeSeconds = 1;
    state.queue.setList(<QueueItem>[
      const QueueItem('b1', 1),
      const QueueItem('b2', 1),
    ], startAt: 0);
    state.db['b2'] = BookAudio(
      id: 'b2',
      title: '第二首',
      artist: '测试歌手',
      albumId: 2,
      cover: '',
      palette: CoverPalette.fallback,
      total: 1,
      episodes: [
        Episode(index: 1, rid: 'wy:186016', name: '第二回', duration: 299),
      ],
    );
    await svc.load(autoplay: true);
    await settle();
    final main = platform.last!;
    main.emitPlaying(true);
    await svc.crossfade.prepareNext(
      'b2:1',
      const CrossfadeSource(_url2),
    );
    expect(svc.crossfade.isPreparedFor('b2:1'), isTrue);

    // 真机交接路径：startCrossfade → _finishCrossfadeHandoff →
    // _pauseStaleTrack()，副轨由 crossfade.cancel() 停掉。
    await svc.next(auto: true).timeout(const Duration(seconds: 3));
    await settle();

    // just_audio 的 stop() 会走 _setPlatformActive(false) → disposePlayer；
    // pause() 只走平台的 pause()。因此 disposePlayer 计数即「stop 次数」。
    expect(platform.disposeCalls, 0, reason: '主播放器没有被 stop/失活');
    expect(main.pauseCount, greaterThanOrEqualTo(1), reason: '交接 pause 旧轨');
    expect(deck.stopCount, greaterThanOrEqualTo(1), reason: '副轨被停掉');
    expect(state.playing, isTrue);
  });
}
