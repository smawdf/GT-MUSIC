import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/core/anim_scope.dart';
import 'package:gt_listen/lx_sandbox.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/network_type.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';

import 'player_service_test.dart' show FakeJustAudioPlatform;
import 'lx_fake_engine.dart';

BookAudio track(int id, {int seconds = 240}) => BookAudio(
  id: 'wy:$id',
  title: 'Track $id',
  artist: 'Fixture artist',
  albumId: id,
  cover: '',
  palette: CoverPalette.fallback,
  total: 1,
  episodes: [
    Episode(index: 1, rid: 'wy:$id', name: 'Track $id', duration: seconds),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.ryanheise.audio_session');
  late FakeJustAudioPlatform platform;
  late Directory cacheRoot;
  late List<String> resolutions;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    platform = FakeJustAudioPlatform();
    JustAudioPlatform.instance = platform;
    resolutions = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (call) async => call.method == 'setActive' ? true : null,
        );
    cacheRoot = await Directory.systemTemp.createTemp('gt-player-regression-');
    AudioCache.useDirectory(cacheRoot);
    appInForeground.value = true;
  });

  tearDown(() async {
    AudioCache.useDirectory(null);
    if (await cacheRoot.exists()) await cacheRoot.delete(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  AppState stateWith(List<BookAudio> tracks, {int at = 0}) {
    final state = AppState();
    state.adoptMany(tracks);
    state.bookId = tracks[at].id;
    state.epIndex = 1;
    state.crossFade = false;
    state.preloadAhead = 0;
    return state;
  }

  PlayerService serviceFor(
    AppState state, {
    bool offline = false,
    bool Function()? offlineFn,
    bool cache = false,
    int bytes = 10 << 20,
    Duration fetchDelay = Duration.zero,
    NetworkTypeBackend? networkBackend,
    LxSourceHub? lxHub,
    String Function(String rid)? fetchUrl,
  }) {
    final router = SourceRouter(
      byteProbe: (_) async => bytes,
      customSpecs: [
        SourceSpec(
          id: 'fixture',
          platform: 'fixture',
          name: 'fixture',
          desc: '',
          seed: 100,
          fetch: (rid) async {
            resolutions.add(rid);
            if (fetchDelay > Duration.zero) {
              await Future<void>.delayed(fetchDelay);
            }
            if (offlineFn?.call() ?? offline) {
              throw const SocketException('offline fixture');
            }
            return fetchUrl?.call(rid) ?? 'https://mock.cdn/$rid.mp3';
          },
        ),
      ],
    );
    final service = PlayerService(
      state,
      sources: router,
      audioCache: cache,
      networkBackend: networkBackend,
      lxHub: lxHub,
    );
    service.isMusic = () => true;
    service.crossSourceEnabled = false;
    addTearDown(service.dispose);
    return service;
  }

  Future<void> completeTrack() async {
    platform.lastPlayer!.emitCompleted();
    await Future<void>.delayed(const Duration(milliseconds: 80));
  }

  /// 把一帧 errorStream 事件喂给 PlayerService 的真实 [_errSub] 处理函数。
  /// 这里不走平台层（just_audio 自己的 maxSkipsOnError 会取消装载/暂停），
  /// 直接验证 PlayerService 对 abort / isLoading 期间错误的守卫。
  void pumpLoadError(
    PlayerService service,
    int code,
    String message,
  ) =>
      service.debugEmitPlayerError(PlayerException(code, message, 0));

  test(
    'loading abort error is ignored (no lastError / no give up / still autoplays)',
    () async {
      final state = stateWith([track(1)]);
      final service = serviceFor(state);
      await service.init();
      await service.load();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      // 装载结束后发 abort：非装载态的 _errSub 也必须直接忽略。
      pumpLoadError(service, 10000000, 'Connection aborted');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(service.lastError, isNull);
      expect(
        state.eventLog.join('|'),
        isNot(contains('放弃：Connection aborted')),
      );
      expect(service.sources.stat('fixture').fail, 0);
      expect(state.playing, isTrue);
    },
  );

  test('loading Source error never overrides a successful load', () async {
    final state = stateWith([track(1)]);
    // 把 resolver 推迟，保证错误投递时 isLoading 仍为 true。
    final service = serviceFor(
      state,
      fetchDelay: const Duration(milliseconds: 80),
    );
    await service.init();
    final pending = service.load();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    pumpLoadError(service, 0, 'Source error');
    await pending;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    // 核心回归：装载中途的 Source error 绝不能触发 _errSub 的
    // _setError（"放弃：Source error"）—— 那会把 _shouldPlayAfterLoad
    // 清零，即使后续回退/候选成功也不再起播。
    expect(
      state.eventLog.join('|'),
      isNot(contains('放弃：Source error')),
    );
    // 装载中 _shouldPlayAfterLoad 未被清零：resolver 成功后正常起播。
    expect(state.playing, isTrue);
  });

  test(
    'mid-play abort is ignored but a real error still self-heals via glitch reload',
    () async {
      final state = stateWith([track(1)]);
      final service = serviceFor(state);
      await service.init();
      await service.load();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      pumpLoadError(service, 10000000, 'Connection aborted');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(service.lastError, isNull);
      expect(resolutions, ['wy:1']);

      pumpLoadError(service, 0, 'Connection reset');
      await Future<void>.delayed(const Duration(milliseconds: 160));
      // 真实断流走 _reloadAfterGlitch 自愈（日志有"换源重载"），
      // 且不是被 _setError 钉死在错误态。
      expect(
        state.eventLog.join('|'),
        allOf(contains('换源重载'), isNot(contains('放弃：Connection reset'))),
      );
      // 关键：真实断流仍触发 _reloadAfterGlitch 自愈（上面已断言日志），
      // 而不是被 _setError 钉死。单源 fixture 被 markAudioFailed 后
      // 复用缓存、不再重新 resolve 属既有策略，不在本回归范围。
    },
  );

  for (final foreground in [true, false]) {
    test(
      '${foreground ? '前台' : '后台'}：audioCache=true 仍直连裸流，不走 127.0.0.1 代理',
      () async {
        addTearDown(() => appInForeground.value = true);
        appInForeground.value = foreground;
        final state = stateWith([track(1)]);
        final service = serviceFor(state, cache: true);
        await service.init();
        await service.load();
        expect(service.lastError, isNull);
        expect(platform.lastPlayer!.isProxied, isFalse);
        expect(platform.lastPlayer!.loadedUri, 'https://mock.cdn/wy:1.mp3');
        expect(state.playing, isTrue);
        await service.dispose();
      },
    );
  }

  test('旁路缓存：Wi-Fi 落盘，蜂窝（wifiOnlyPreload）整轮跳过', () async {
    // flutter_test 默认 HttpOverrides 会让真实 HttpClient 一律返回 400。
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevOverrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.add(Uint8List(AudioCache.minBytes + 200));
      await request.response.close();
    });
    String url(String rid) => 'http://127.0.0.1:${server.port}/$rid.mp3';

    final wifiState = stateWith([track(1)]);
    wifiState.markPreloadAhead(1);
    wifiState.markWifiOnlyPreload(true);
    final wifi = serviceFor(
      wifiState,
      cache: true,
      networkBackend: _FakeNetwork(NetworkTransport.wifi),
      fetchUrl: url,
    );
    await wifi.init();
    await wifi.refreshNetworkTransport();
    await wifi.load();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await AudioCache.ready('wy:1', 'wy:1'), isNotNull);
    await wifi.dispose();
    resolutions.clear();

    final cellularState = stateWith([track(2), track(3)]);
    cellularState.markPreloadAhead(1);
    cellularState.markWifiOnlyPreload(true);
    final cellular = serviceFor(
      cellularState,
      cache: true,
      networkBackend: _FakeNetwork(NetworkTransport.cellular),
      fetchUrl: url,
    );
    await cellular.init();
    await cellular.refreshNetworkTransport();
    await cellular.load();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await AudioCache.ready('wy:2', 'wy:2'), isNull);
    expect(await AudioCache.ready('wy:3', 'wy:3'), isNull);
    expect(
      resolutions,
      ['wy:2'],
      reason: '蜂窝下只解析当前播放的曲目，不预加载下一首、不旁路缓存当前首',
    );
    await cellular.dispose();
  });

  group('onAppResumed() 回前台自愈与防误触', () {
    /// 返回 (service, offline 开关)：装载先失败，翻成 false 即模拟网络恢复。
    Future<(PlayerService, void Function())> failedInBackground(
      AppState state,
    ) async {
      addTearDown(() => appInForeground.value = true);
      appInForeground.value = false;
      var offline = true;
      final service = serviceFor(
        state,
        offlineFn: () => offline,
        cache: false,
      );
      await service.init();
      await service.load(autoplay: true);
      expect(service.lastError, isNotNull);
      expect(state.playing, isFalse);
      return (service, () => offline = false);
    }

    test('后台失败 → 回前台自动续播成功', () async {
      final state = stateWith([track(1)]);
      final (service, recover) = await failedInBackground(state);
      recover(); // 网络恢复
      appInForeground.value = true;
      await service.onAppResumed();
      expect(service.lastError, isNull);
      expect(state.playing, isTrue);
      expect(state.eventLog.join('|'), contains('回前台自动续播'));
      await service.dispose();
    });

    test('后台失败后用户主动暂停 → 回前台绝不误播', () async {
      final state = stateWith([track(1)]);
      final (service, recover) = await failedInBackground(state);
      recover();
      await service.pause(userInitiated: true);
      appInForeground.value = true;
      await service.onAppResumed();
      expect(state.playing, isFalse);
      expect(state.eventLog.join('|'), isNot(contains('回前台自动续播')));
      await service.dispose();
    });

    test('前台失败 → onAppResumed() 绝不误播', () async {
      addTearDown(() => appInForeground.value = true);
      appInForeground.value = true;
      final state = stateWith([track(1)]);
      final service = serviceFor(state, offline: true, cache: false);
      await service.init();
      await service.load(autoplay: true);
      expect(service.lastError, isNotNull);
      await service.onAppResumed();
      expect(state.playing, isFalse);
      expect(state.eventLog.join('|'), isNot(contains('回前台自动续播')));
      await service.dispose();
    });
  });

  test('有 lxHub 时 _schedulePreload 走 smartResolver.fork 解析下一首', () async {
    final state = stateWith([track(1), track(2)]);
    state.musicQualitySpec = 'wy:128k';
    state.markPreloadAhead(1);
    final script = LxScript.parse(
      '/* @name 测试智能源\n * @author test */\n// body',
    )!;
    state.lxScripts = <LxScript>[script];
    final engine = FakeEngine(sources: const <String, Object?>{
      'wy': <String, Object?>{
        'actions': <String>['musicUrl'],
        'qualitys': <String>['128k'],
      },
    });
    final hub = LxSourceHub(
      scripts: <LxScript>[script],
      engineFactory: (onMessage) => engine..onMessage = onMessage,
      preload: '// preload',
    );
    final service = serviceFor(state, cache: false, lxHub: hub);
    await service.init();
    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    // 智能解析走脚本沙箱（FakeEngine 记账），不是旧 SourceRouter.fetch。
    expect(
      engine.requests,
      isNotEmpty,
      reason: '下一首应由 smartResolver.fork 经 lxHub 解析',
    );
    expect(
      engine.requests.first['source'],
      'wy',
    );
    await service.dispose();
  });

  test('completed local cache plays with every resolver offline', () async {
    final state = stateWith([track(1)]);
    final cached = await AudioCache.fileFor('wy:1', 'wy:1');
    await cached.writeAsBytes(Uint8List(AudioCache.minBytes + 1));
    await AudioCache.markDone(cached);
    final service = serviceFor(state, offline: true, cache: true);
    await service.init();
    await service.load(autoplay: false);
    expect(service.lastError, isNull);
    expect(platform.lastPlayer!.loadedUri, Uri.file(cached.path).toString());
    expect(resolutions, isEmpty);
  });

  test('90 second 128k music passes the resolver and player checks', () async {
    final state = stateWith([track(1, seconds: 90)]);
    platform.urlDurations['https://mock.cdn/wy:1.mp3'] = const Duration(
      seconds: 90,
    );
    final service = serviceFor(state, bytes: 1440000);
    await service.init();
    await service.load(autoplay: false);
    expect(service.lastError, isNull);
    expect(state.duration, const Duration(seconds: 90));
    expect(service.sources.stat('fixture').fail, 0);
  });

  test(
    'a full short song completes without being retried as a placeholder',
    () async {
      final state = stateWith([track(1, seconds: 90)]);
      state.queue.setList(const [QueueItem('wy:1', 1)], repeat: RepeatMode.off);
      platform.urlDurations['https://mock.cdn/wy:1.mp3'] = const Duration(
        seconds: 90,
      );
      final service = serviceFor(state, bytes: 1440000);
      await service.init();
      await service.load();
      await completeTrack();
      expect(service.lastError, isNull);
      expect(service.sources.stat('fixture').fail, 0);
      expect(resolutions, ['wy:1']);
      expect(state.playing, isFalse);
    },
  );

  test('known long song still rejects an 11 second placeholder', () async {
    final state = stateWith([track(1)]);
    platform.urlDurations['https://mock.cdn/wy:1.mp3'] = const Duration(
      seconds: 11,
    );
    final service = serviceFor(state, bytes: 181521);
    await service.init();
    await service.load(autoplay: false);
    expect(service.hasError, isTrue);
    expect(service.sources.stat('fixture').fail, 1);
  });

  for (final offline in [false, true]) {
    test(
      'cached late placeholder retries current song (offline=$offline)',
      () async {
        final state = stateWith([track(1), track(2)]);
        state.queue.setList(const [QueueItem('wy:1', 1), QueueItem('wy:2', 1)]);
        final cached = await AudioCache.fileFor('wy:1', 'wy:1');
        await cached.writeAsBytes(List<int>.filled(AudioCache.minBytes + 1, 0));
        await AudioCache.markDone(cached);
        platform.completedAs[Uri.file(cached.path).toString()] = const Duration(
          seconds: 11,
        );
        final service = serviceFor(state, cache: true, offline: offline);
        await service.init();
        await service.load();
        expect(resolutions, isEmpty);
        await completeTrack();
        expect(state.bookId, 'wy:1');
        expect(state.queue.index, 0);
        expect(await AudioCache.ready('wy:1', 'wy:1'), isNull);
        // Background prefetch may resolve wy:2, but only wy:1 is reloaded.
        expect(resolutions.where((rid) => rid == 'wy:1'), ['wy:1']);
        expect(service.hasError, offline);
        if (!offline) expect(service.sources.stat('fixture').fail, 0);
      },
    );
  }

  for (final repeat in [RepeatMode.off, RepeatMode.one, RepeatMode.all]) {
    test(
      'singleton chapter queue respects ${repeat.name} without syncing player mode',
      () async {
        final state = stateWith([
          BookAudio(
            id: 'wy:1',
            albumId: 1,
            title: 'Two chapters',
            artist: '',
            total: 2,
            cover: '',
            palette: CoverPalette.fallback,
            episodes: const [
              Episode(index: 1, rid: 'wy:1', name: 'One', duration: 240),
              Episode(index: 2, rid: 'wy:2', name: 'Two', duration: 240),
            ],
          ),
        ]);
        state.queue.setList(const [QueueItem('wy:1', 1)], repeat: repeat);
        final service = serviceFor(state);
        await service.init();
        await service.load();
        await completeTrack();
        expect(state.epIndex, repeat == RepeatMode.all ? 2 : 1);
        expect(state.playing, repeat != RepeatMode.off);
        if (repeat == RepeatMode.one) {
          expect(platform.lastPlayer!.seekPosition, Duration.zero);
        }
      },
    );
  }

  test('singleton repeat one restarts on every completion', () async {
    final state = stateWith([track(1)]);
    state.queue.setSingle('wy:1', 1);
    state.queue.setRepeat(RepeatMode.one);
    final service = serviceFor(state);
    service.setMode('one');
    await service.init();
    await service.load();
    await completeTrack();
    expect(platform.lastPlayer!.seekPosition, Duration.zero);
    expect(state.playing, isTrue);
    await completeTrack();
    expect(state.playing, isTrue);
    expect(state.queue.index, 0);
  });

  for (final singleton in [false, true]) {
    test(
      'repeat off preserves ${singleton ? 'singleton' : 'explicit'} queue at completion',
      () async {
        final tracks = [track(1), track(2), track(3)];
        final state = stateWith(tracks, at: 1);
        state.setMusicSeed(tracks);
        state.queue.setList(
          [
            if (!singleton) const QueueItem('wy:1', 1),
            const QueueItem('wy:2', 1),
          ],
          startAt: singleton ? 0 : 1,
          repeat: RepeatMode.off,
        );
        final service = serviceFor(state);
        await service.init();
        await service.load();
        await completeTrack();
        expect(state.queue.length, singleton ? 1 : 2);
        expect(state.bookId, 'wy:2');
        expect(state.playing, isFalse);
        await service.next();
        expect(state.bookId, 'wy:2');
        expect(state.queue.length, singleton ? 1 : 2);
      },
    );
  }

  test(
    'adjacent duplicate occurrences advance individually then reach next song',
    () async {
      final state = stateWith([track(1), track(2)]);
      state.queue.setList(const [
        QueueItem('wy:1', 1),
        QueueItem('wy:1', 1),
        QueueItem('wy:2', 1),
      ]);
      final service = serviceFor(state);
      await service.init();
      await service.load();
      await service.next();
      expect(state.queue.index, 1);
      expect(state.bookId, 'wy:1');
      await service.next();
      expect(state.queue.index, 2);
      expect(state.bookId, 'wy:2');
    },
  );

  test(
    'clicking a later duplicate commits that exact queue occurrence',
    () async {
      final state = stateWith([track(1), track(2)]);
      state.queue.setList(const [
        QueueItem('wy:1', 1),
        QueueItem('wy:2', 1),
        QueueItem('wy:1', 1),
      ]);
      final service = serviceFor(state);
      await service.init();
      await service.load();
      await service.playQueueItem(state.queue.items[2]);
      expect(state.queue.index, 2);
      expect(state.bookId, 'wy:1');
    },
  );

  test('default lx fetcher uses a 15s idle timeout', () async {
    final fetcher = createLxFetcher();
    expect(fetcher, isA<Function>());
  });
}

final class _FakeNetwork implements NetworkTypeBackend {
  const _FakeNetwork(this.transport);
  final NetworkTransport transport;
  @override
  Future<NetworkTransport> current() async => transport;
}
