// 双修复回归：MiniPlayerCapsule 连续拖拽不卸载 GestureDetector；
// 冷启动/长暂停/死沙箱/单 lx 音源/冷却五条恢复链路不被误判成「没有可用的音源」。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/core/anim_scope.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_sandbox.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/smart_failover.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';

import 'lx_fake_engine.dart';

const _channel = MethodChannel('com.ryanheise.audio_session');
const _script = LxScript(id: 's1', name: '测试脚本', raw: '', enabled: true);
const _rid = 'wy:186016';
const _url1 = 'http://cdn.test/wy/v1.mp3';
const _url2 = 'http://cdn.test/wy/v2.mp3';

class _Platform extends JustAudioPlatform {
  final Map<String, String> errorsByUrl = <String, String>{};
  _Player? last;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    last = _Player(request.id, this);
    return last!;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest r) async =>
      DisposePlayerResponse();

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest r,
  ) async => DisposeAllPlayersResponse();
}

class _Player extends AudioPlayerPlatform {
  _Player(super.id, this.platform);
  final _Platform platform;
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  final _data = StreamController<PlayerDataMessage>.broadcast();
  String? loadedUri;
  final Completer<PlayResponse> _play = Completer<PlayResponse>();

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;
  @override
  Stream<PlayerDataMessage> get playerDataMessageStream => _data.stream;

  void _emitReady(Duration position) {
    _events.add(PlaybackEventMessage(
      processingState: ProcessingStateMessage.ready,
      updatePosition: position,
      updateTime: DateTime.now(),
      bufferedPosition: position,
      duration: const Duration(seconds: 299),
      icyMetadata: null,
      currentIndex: 0,
      androidAudioSessionId: null,
    ));
  }

  void _emitPlaying(bool value) {
    _data.add(PlayerDataMessage(playing: value, volume: 1.0, speed: 1.0));
  }

  @override
  Future<LoadResponse> load(LoadRequest r) async {
    final m = r.audioSourceMessage;
    final src = m is UriAudioSourceMessage
        ? m
        : m is ConcatenatingAudioSourceMessage && m.children.isNotEmpty
            ? m.children.first
            : null;
    if (src is UriAudioSourceMessage) {
      final err = platform.errorsByUrl[src.uri];
      if (err != null) throw PlatformException(code: '403', message: err);
      loadedUri = src.uri;
      _emitReady(Duration.zero);
    }
    return LoadResponse(duration: const Duration(seconds: 299));
  }

  @override
  Future<PlayResponse> play(PlayRequest r) async {
    _emitPlaying(true);
    if (!_play.isCompleted) _play.complete(PlayResponse());
    return _play.future;
  }

  @override
  Future<PauseResponse> pause(PauseRequest r) async {
    _emitPlaying(false);
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest r) async {
    _emitReady(r.position ?? Duration.zero);
    return SeekResponse();
  }

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest r) async =>
      SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(SetShuffleModeRequest r) async =>
      SetShuffleModeResponse();
  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest r) async =>
      SetVolumeResponse();
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest r) async =>
      SetSpeedResponse();
  @override
  Future<DisposeResponse> dispose(DisposeRequest r) async {
    await _events.close();
    await _data.close();
    return DisposeResponse();
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Platform platform;
  late List<String> scriptCalls;
  late LxSourceHub hub;
  late List<FakeEngine> engines;
  late Directory root;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    platform = _Platform();
    JustAudioPlatform.instance = platform;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (c) async => true);
    root = await Directory.systemTemp.createTemp('swipe-resume-');
    AudioCache.useDirectory(root);
    scriptCalls = <String>[];
    engines = <FakeEngine>[];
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
      episodes: [Episode(index: 1, rid: _rid, name: '第一回', duration: 299)],
    );
    s.bookId = 'b1';
    s.epIndex = 1;
    s.crossFade = false;
    s.smartFailover = SmartFailoverConfig.defaults;
    s.lxScripts = <LxScript>[_script];
    return s;
  }

  /// 每次建沙箱调用 engineFactory 都计一次；返回 URL#1 → URL#2 → …
  LxSourceHub makeHub({
    bool empty = false,
    String url1 = _url1,
    String url2 = _url2,
  }) {
    return LxSourceHub(
      scripts: empty ? const <LxScript>[] : <LxScript>[_script],
      engineFactory: (onMessage) {
        final index = engines.length;
        final engine = FakeEngine();
        var resolveCalls = 0;
        engines.add(engine);
        engine.onMessage = (m) {
          if (m['action'] == 'destroy') {
            // 模拟引擎在 sandbox.dispose() 时已经 closed：destroy 抛错后
            // LxSandbox._closed=true，缓存实例在下一次 musicUrl 时被换成新盒。
            throw const LxScriptError('closed', kind: LxErrorKind.closed);
          }
          if (m['action'] == 'response' && m['data'] is Map) {
            final data = Map<String, Object?>.from(m['data'] as Map);
            final r = data['result'];
            if (r is Map && r['data'] is Map) {
              final track = Map<String, Object?>.from(r['data'] as Map);
              final idx = resolveCalls < 2 ? resolveCalls : 1;
              resolveCalls++;
              final url = idx == 0 ? url1 : url2;
              scriptCalls.add('resolve#${index + 1}:$url');
              track['url'] = url;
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
  }

  PlayerService makeService(
    AppState state, {
    required SourceRouter router,
  }) {
    final svc = PlayerService(
      state,
      sources: router,
      audioCache: false,
      lxHub: hub,
    );
    svc.isMusic = () => true;
    svc.crossSourceEnabled = false;
    addTearDown(svc.dispose);
    return svc;
  }

  SourceRouter routerFor(LxSourceHub h, {bool includeBuiltin = false}) =>
      SourceRouter(
        includeMusicBuiltin: includeBuiltin,
        extraSpecs: <SourceSpec>[...h.specs],
      );

  Future<void> settle([int ms = 140]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  testWidgets('Swipe-1: 连续上滑跨 p=0.16 再下滑不取消手势', (tester) async {
    final progress = ValueNotifier<double>(0.0);
    var starts = 0;
    var updates = 0;
    var ends = 0;
    var cancels = 0;
    var maxProgress = 0.0;
    final state = stateWith();

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MiniPlayerCapsule(
          state: state,
          bookId: 'b1',
          onOpen: () {},
          onToggle: () {},
          onNext: () {},
          sheetProgress: progress,
          onVerticalDragStart: (_) => starts++,
          onVerticalDragUpdate: (d) {
            updates++;
            final value = (progress.value - (d.primaryDelta ?? 0) / 300)
                .clamp(0.0, 1.0);
            progress.value = value;
            if (value > maxProgress) maxProgress = value;
          },
          onVerticalDragEnd: (_) => ends++,
          onVerticalDragCancel: () => cancels++,
        ),
      ),
    ));

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(MiniPlayerCapsule)),
    );
    // 多次小步上滑，全程 > 0.16，直到 > 0.5（每步 60px / 300 = 0.2）。
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump();
    }
    expect(progress.value, greaterThan(0.5));
    // 不松手，反向滑回 < 0.16，检验 GestureDetector 没在阈值处被卸载。
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(0, 60));
      await tester.pump();
    }
    expect(progress.value, lessThan(0.16));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(starts, 1);
    expect(updates, greaterThan(0));
    expect(maxProgress, greaterThan(0.4));
    expect(cancels, 0, reason: '跨 p=0.16 不应卸载拖拽监听器');
    expect(ends, 1);
  });

  test('Resume-1: 冷启动空 hub 在 load 时自动同步脚本', () async {
    final state = stateWith();
    hub = makeHub(empty: true);
    final svc = makeService(state, router: routerFor(hub));
    expect(hub.scripts, isEmpty);

    await svc.load(autoplay: true);
    await settle();

    expect(hub.scripts.map((s) => s.id), contains(_script.id));
    expect(svc.lastError, isNull);
    expect(svc.lastError, isNot('没有可用的音源'));
    expect(state.playing, isTrue);
    expect(scriptCalls, isNotEmpty);
    final loaded = platform.last?.loadedUri;
    expect(loaded, isNotNull);
    expect(loaded, isNot(contains('没有可用的音源')));
  });

  test('Resume-2: 长暂停后 play 不复用过期 URL，重新解析 URL#2', () async {
    hub = makeHub();
    final state = stateWith();
    final svc = makeService(state, router: routerFor(hub));
    await svc.init();
    await svc.load(autoplay: true);
    await settle();
    expect(scriptCalls, hasLength(1));
    expect(platform.last!.loadedUri, _url1);

    await svc.pause();
    svc.remoteUrlReuseTtl = Duration.zero;
    state.position = const Duration(seconds: 42);
    await svc.play();
    await settle();

    expect(scriptCalls, hasLength(2));
    expect(platform.last!.loadedUri, _url2);
    expect(state.playing, isTrue);
    expect(svc.lastError, isNull);
  });

  test('Resume-3: 失活沙箱超时后 hub 自动丢弃重建引擎并返回新 URL', () async {
    // 引擎 #1 首次解析成功并被缓存；第二次调用模拟长暂停后沙箱僵死无响应，
    // 触发 hadCached && LxErrorKind.timeout 自愈 → _drop → 重建引擎 #2 返回 URL#2。
    var engine0Calls = 0;
    hub = LxSourceHub(
      scripts: <LxScript>[_script],
      attemptTimeout: const Duration(milliseconds: 120),
      engineFactory: (onMessage) {
        final index = engines.length;
        final fake = FakeEngine();
        engines.add(fake);
        fake.onMessage = (m) {
          if (m['action'] == 'response' && m['data'] is Map) {
            final data = Map<String, Object?>.from(m['data'] as Map);
            final r = data['result'];
            if (r is Map && r['data'] is Map) {
              if (index == 0) {
                engine0Calls++;
                if (engine0Calls >= 2) {
                  // 模拟长暂停后旧沙箱无响应，逼出超时自愈重建。
                  return;
                }
              }
              final track = Map<String, Object?>.from(r['data'] as Map);
              track['url'] = index == 0 ? _url1 : _url2;
              data['result'] = <String, Object?>{...r, 'data': track};
              onMessage(<String, Object?>{...m, 'data': data});
              return;
            }
          }
          onMessage(m);
        };
        return fake;
      },
      preload: '// preload',
    );
    final first = await hub.musicUrl(lxSource: 'wy', rid: _rid);
    expect(first.url, _url1);
    expect(engines, hasLength(1));

    final second = await hub.musicUrl(lxSource: 'wy', rid: _rid);
    expect(engines, hasLength(2), reason: '旧沙箱超时后必须丢弃并重建新引擎');
    expect(second.url, _url2);
  });

  test('Resume-4: includeMusicBuiltin=false 时唯一 lx 音源不被故障重载排除',
      () async {
    hub = makeHub(url1: _url1, url2: _url2);
    final state = stateWith();
    final svc = makeService(state, router: routerFor(hub));
    await svc.init();
    await svc.load(autoplay: true);
    await settle();
    expect(platform.last!.loadedUri, _url1);

    // 防护检查：_onPlayerError 的 abort/isLoading 早退在 player.dart 2215 前，
    // 此处非装载态、403 故障，随后走 _reloadAfterGlitch。
    svc.debugEmitPlayerError(PlayerException(403, 'expired', 0));
    await settle(220);
    expect(state.eventLog.join('|'), contains('换源重载'));

    expect(scriptCalls, hasLength(2));
    expect(platform.last!.loadedUri, isNotEmpty);
    expect(svc.lastError, isNull);
    expect(svc.lastError, isNot('没有可用的音源'));
    expect(state.playing, isTrue);
  });

  test('Resume-5: clearCooldowns 解冻来源，onAppResumed 可立刻 resolve', () async {
    hub = makeHub();
    final router = routerFor(hub);
    // lx-wy 是 AndyHub.specs 里的 ID；置冷却后由 clearCooldowns 解冻。
    const id = 'lx-wy';
    final st = router.stat(id);
    st.cooldownUntil = DateTime.now().add(const Duration(minutes: 5));
    st.fail = 3;
    expect(st.cooling, isTrue);

    final state = stateWith();
    final svc = makeService(state, router: router);
    await svc.init();
    // 直接调用 clearCooldowns：企业策略冻结统计时 init() 会异步重建 _stats。
    router.clearCooldowns();
    expect(st.cooldownUntil, isNull);
    await svc.onAppResumed();

    final resolved = await router.resolve(_rid);
    expect(resolved, isNotNull);
    expect(svc.lastError, isNull);
  });
}
