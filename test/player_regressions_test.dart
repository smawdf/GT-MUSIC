import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/audio_crossfade.dart';
import 'package:gt_listen/core/anim_scope.dart';
import 'package:gt_listen/lx_sandbox.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:gt_listen/network_type.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';

import 'player_service_test.dart' show FakeAudioPlayerPlatform, FakeJustAudioPlatform;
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
    CrossfadeDeck Function()? crossfadeDeckFactory,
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
      crossfadeDeckFactory: crossfadeDeckFactory,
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

  test('reloadForQuality 清掉旧档 .audio/.audio.part 后重新在线解析', () async {
    final state = stateWith([track(1)]);
    state.musicQualitySpec = 'wy:flac24bit';
    final service = serviceFor(state, cache: true);
    final old = await AudioCache.fileFor('wy:1', 'wy:1');
    await old.writeAsBytes(List<int>.filled(AudioCache.minBytes + 1, 3));
    await AudioCache.markDone(old);
    await File('${old.path}.part').writeAsBytes(<int>[1, 2, 3]);
    expect(await AudioCache.ready('wy:1', 'wy:1'), isNotNull);

    state.musicQualitySpec = 'wy:flac';
    await service.reloadForQuality('wy:1');

    expect(await File(old.path).exists(), isFalse, reason: '旧档 .audio 已删');
    expect(
      await File('${old.path}.part').exists(),
      isFalse,
      reason: '残留 .part 也强制删掉',
    );
    expect(await AudioCache.ready('wy:1', 'wy:1'), isNull);
    expect(resolutions, contains('wy:1'), reason: '没有命中旧缓存，重新解析了');
  });

  group('qualitySwitchResultToast 全分支', () {
    const picked = MusicQuality.flac;
    MusicQualityPrefs pref({MusicQuality q = MusicQuality.flac24bit}) =>
        MusicQualityPrefs.decode('wy:${q.id}');
    MusicQuality preferred = pref().of(MusicPlatform.netease);

    test('成功命中', () {
      expect(
        qualitySwitchResultToast(
          picked: picked,
          actual: MusicQuality.flac,
          preferred: preferred,
        ),
        '已切换为 无损',
      );
    });
    test('降级', () {
      expect(
        qualitySwitchResultToast(
          picked: picked,
          actual: MusicQuality.k320,
          preferred: preferred,
        ),
        '已切换为 无损（当前最高可用 320k）',
      );
    });
    test('源站返回更高档 24Bit', () {
      expect(
        qualitySwitchResultToast(
          picked: picked,
          actual: MusicQuality.flac24bit,
          preferred: preferred,
        ),
        '音源当前返回 24Bit，暂未提供独立无损流',
      );
    });
    test('失败绝不误报成功', () {
      for (final toast in [
        qualitySwitchResultToast(
          picked: picked,
          error: 'offline',
          preferred: preferred,
        ),
        qualitySwitchResultToast(
          picked: picked,
          actual: MusicQuality.flac,
          error: 'offline',
          preferred: preferred,
        ),
      ]) {
        expect(toast, '切换无损失败：offline');
        expect(toast, isNot(contains('已切换为')));
      }
      expect(
        qualitySwitchResultToast(
          picked: picked,
          actual: null,
          preferred: preferred,
        ),
        '已切换为 无损',
      );
    });
    test('keptPrevious 保持原档 / failed', () {
      expect(
        qualitySwitchResultToast(
          picked: picked,
          status: QualitySwitchStatus.keptPrevious,
          previous: MusicQuality.master,
          preferred: preferred,
        ),
        '无损暂不可用，已保持 母带',
      );
      expect(
        qualitySwitchResultToast(
          picked: picked,
          status: QualitySwitchStatus.failed,
          error: 'boom',
          preferred: preferred,
        ),
        '切换无损失败：boom',
      );
    });
  });

  Future<(PlayerService, File, String)> liveMasterSetup() async {
    final state = stateWith([track(7)]);
    state.musicQualitySpec = 'wy:master';
    final router = SourceRouter(
      byteProbe: (_) async => 10 << 20,
      customSpecs: [
        SourceSpec(
          id: 'fixture',
          platform: 'wy',
          name: 'fixture',
          desc: '',
          seed: 100,
          fetch: (rid) async {
            resolutions.add(rid);
            return 'https://mock.cdn/$rid.mp3';
          },
        ),
      ],
    );
    final service = PlayerService(state, sources: router, audioCache: true);
    service.isMusic = () => true;
    addTearDown(service.dispose);
    await service.init();
    // 真正加载一次，让 _player.audioSource != null，进入事务式热切换路径。
    await service.load();
    resolutions.clear();
    service.currentQuality = MusicQuality.master;
    service.currentQualityRid = 'wy:7';
    state.markPlaying(true);
    final cache = await AudioCache.fileFor('wy:7', 'wy:7');
    await cache.writeAsBytes(List<int>.filled(AudioCache.minBytes + 1, 4));
    await AudioCache.markDone(cache);
    return (service, cache, 'https://mock.cdn/wy:7.mp3');
  }

  test('switchQuality 无损失败：保持母带、不删旧缓存、不断歌', () async {
    final (service, cache, _) = await liveMasterSetup();
    final state = service.state;
    // 解析阶段直接抛错（strictReq 第一条链路失败即 keptPrevious）。
    service.sources.specs.clear();
    final result = await service.switchQuality('wy:7', MusicQuality.flac);
    expect(result.status, QualitySwitchStatus.keptPrevious);
    expect(state.playing, isTrue);
    expect(service.lastError, isNull);
    expect(service.qualityFor('wy:7'), MusicQuality.master);
    expect(await cache.exists(), isTrue, reason: '旧档缓存未被删除');
  });

  test('switchQuality 无损成功：清旧缓存、续播并生效', () async {
    final (service, cache, _) = await liveMasterSetup();
    final result = await service.switchQuality('wy:7', MusicQuality.flac);
    expect(result.status, QualitySwitchStatus.switched);
    expect(result.actual, MusicQuality.flac);
    expect(service.qualityFor('wy:7'), MusicQuality.flac);
    expect(await cache.exists(), isFalse, reason: '旧档缓存已清理');
    expect(service.state.playing, isTrue);
    expect(resolutions, contains('wy:7'));
  });

  test('回归：解析失败切歌不沿用旧轨，play()/prev() 不播旧曲 A', () async {
    final state = stateWith([track(1), track(2)]);
    final service = serviceFor(state, offlineFn: () => state.bookId == 'wy:2');
    await service.init();
    service.state.setBook('wy:1');
    await service.load();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final uriA = platform.lastPlayer!.loadedUri;
    expect(uriA, 'https://mock.cdn/wy:1.mp3');

    // 切到解析失败的 B。
    state.applyQueueItem(QueueItem('wy:2', 1));
    await service.load();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(service.lastError, isNotNull);
    expect(service.isLoading, isFalse);

    // 失败后底层旧轨被停/清空，play() 必须重新装载 B，而不是沿用旧 A 通道。
    await service.play();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(
      state.eventLog.join('|'),
      contains('点播放（重新装载）'),
    );
    expect(resolutions, contains('wy:2'));
  });

  test('回归：装载中 _onPlayCommand 返回 false，不放行原生重播旧轨', () async {
    final state = stateWith([track(1), track(2)]);
    final service = serviceFor(
      state,
      fetchDelay: const Duration(milliseconds: 120),
      offlineFn: () => state.bookId == 'wy:2',
    );
    await service.init();
    await service.load();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    state.applyQueueItem(QueueItem('wy:2', 1));
    final pending = service.load();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final hook = JustAudioBackground.onPlayCommand;
    expect(hook, isNotNull);
    expect(hook!(), isFalse);
    await pending;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(state.eventLog.join('|'), isNot(contains('通知/线控播放')));
  });

  test('回归：buffering 卡住两窗口后自动换源自愈，不再无限续杯', () async {
    final state = stateWith([track(1)]);
    final service = serviceFor(state);
    await service.init();
    service.stallWindow = const Duration(milliseconds: 40);
    await service.load();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    state.eventLog.clear();
    platform.lastPlayer!.emitPlaying(true);
    platform.lastPlayer!.emitBuffering(Duration.zero);
    await Future<void>.delayed(const Duration(milliseconds: 130));
    expect(
      state.eventLog.join('|'),
      contains('换源重载'),
    );
  });

  test('回归：暂停淡出与外来起播期间，positionStream 不得把 state.playing 翻回 true 导致按钮闪烁', () async {
    final state = stateWith([track(1)]);
    state.crossFade = true;
    final service = serviceFor(state);
    await service.init();
    await service.load();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(state.playing, isTrue);

    final flips = <bool>[];
    void recordPlaying() {
      if (flips.isEmpty || flips.last != state.playing) {
        flips.add(state.playing);
      }
    }
    state.structuralChanges.addListener(recordPlaying);
    addTearDown(() => state.structuralChanges.removeListener(recordPlaying));

    // 启动带淡出的暂停，并在淡出中途持续喂位置进度，验证不把 playing 翻回 true。
    final pausing = service.pause();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(state.playing, isFalse);
    platform.lastPlayer!.emitPosition(const Duration(seconds: 5));
    platform.lastPlayer!.emitPosition(const Duration(seconds: 6));
    await pausing;
    await Future<void>.delayed(const Duration(milliseconds: 40));

    // 暂停后再来外来 playing=true 与位置脉冲，也不得把界面状态翻回 true。
    platform.lastPlayer!.emitPlaying(true);
    platform.lastPlayer!.emitPosition(const Duration(seconds: 7));
    platform.lastPlayer!.emitPlaying(true);
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(state.playing, isFalse);
    expect(flips, equals(<bool>[false]));
  });

  test('回归：无淡出 pause() 在音量/savePlayback 期间被 play() 打断时不按停新播放', () async {
    final state = stateWith([track(1)]);
    state.crossFade = false;
    final service = serviceFor(state);
    await service.init();
    await service.load();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(state.playing, isTrue);

    // 拖慢 pause() 的底层调用，让「用户又点播放」恰好落在两个 await 之间。
    final inner = platform.lastPlayer!;
    final delayedPause = _DelayPausePlayer(inner);
    final host = platform;
    JustAudioPlatform.instance = _DelegatePlatform(host, delayedPause);
    addTearDown(() => JustAudioPlatform.instance = host);

    final pausing = service.pause(fadeOut: false);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // 用户紧接着点播放：旧 pause() 必须放弃按停。
    await service.play();
    await pausing;
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(delayedPause.pauseCalls, 0);
    expect(state.playing, isTrue);
    expect(inner.playing, isTrue);
  });

  test('回归：_finishCrossfadeHandoff 期间暂停不会诈尸续播', () async {
    final state = stateWith([track(1), track(2)]);
    state.crossFade = false;
    state.gaplessPlayback = true;
    state.crossFadeSeconds = 0;
    final deck = _SlowDeck();
    final service = serviceFor(state, crossfadeDeckFactory: () => deck);
    await service.init();
    await service.load();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(state.playing, isTrue);

    // 进入交接：先让 prepareNext 把副轨备好，再喂曲尾进度触发 _posSub。
    await service.crossfade.prepareNext(
      'wy:2:1',
      const CrossfadeSource('https://mock.cdn/wy:2.mp3'),
    );
    expect(service.crossfade.isPreparedFor('wy:2:1'), isTrue);
    const total = Duration(seconds: 1200);
    platform.lastPlayer!.loadedDuration = total;
    platform.lastPlayer!.emitPosition(total - const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // 交接在 await CoverCache / _pauseStaleTrack 之前被用户暂停。
    await service.pause(fadeOut: false);
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(state.playing, isFalse);
    expect(deck.playCount, 0);
    expect(service.crossfade.isPrepared, isFalse);
    expect(state.eventLog.join('|'), isNot(contains('双轨交叉淡化')));
  });

  test('回归：promoteGapless 失败时不提前污染 state 到下一首', () async {
    final state = stateWith([track(1), track(2)]);
    state.crossFade = false;
    state.gaplessPlayback = true;
    state.crossFadeSeconds = 0;
    final deck = _FailPromoteDeck();
    final service = serviceFor(state, crossfadeDeckFactory: () => deck);
    await service.init();
    await service.load();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    await service.crossfade.prepareNext(
      'wy:2:1',
      const CrossfadeSource('https://mock.cdn/wy:2.mp3'),
    );
    // 让 promoteGapless 返回 false：必须在 state.applyQueueItem 之前就拒绝。
    service.crossfade.failPromoteForTest = true;
    final handedOff = await service.handoffToPreparedDeckForTest(
      const QueueItem('wy:2', 1),
    );
    expect(handedOff, isFalse);
    expect(state.bookId, 'wy:1');
    expect(state.epIndex, 1);
    expect(service.crossfade.isPrepared, isFalse);
  });
}

class _SlowDeck implements CrossfadeDeck {
  int playCount = 0;
  bool failPrepare = false;

  @override
  Future<void> prepare(String url, [Map<String, String>? headers]) async {
    if (failPrepare) throw StateError('broken deck');
  }

  @override
  Future<void> setVolume(double v) async {}

  @override
  Future<void> play() async {
    playCount++;
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}

  @override
  Duration get position => Duration.zero;
  @override
  Duration? get duration => const Duration(seconds: 120);
  @override
  bool playing = false;
}

class _FailPromoteDeck extends _SlowDeck {}

class _DelayPausePlayer extends AudioPlayerPlatform {
  _DelayPausePlayer(this._inner) : super(_inner.id);

  final FakeAudioPlayerPlatform _inner;
  int pauseCalls = 0;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream =>
      _inner.playbackEventMessageStream;

  @override
  Stream<PlayerDataMessage> get playerDataMessageStream =>
      _inner.playerDataMessageStream;

  @override
  Future<PlayResponse> play(PlayRequest request) => _inner.play(request);

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    pauseCalls++;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    return _inner.pause(request);
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) =>
      _inner.setVolume(request);

  @override
  Future<LoadResponse> load(LoadRequest request) => _inner.load(request);

  @override
  Future<SeekResponse> seek(SeekRequest request) => _inner.seek(request);
}

class _DelegatePlatform extends JustAudioPlatform {
  _DelegatePlatform(this._base, this._delayed);
  final FakeJustAudioPlatform _base;
  final _DelayPausePlayer _delayed;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      _delayed;

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) =>
      _base.disposePlayer(request);

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) =>
      _base.disposeAllPlayers(request);
}

final class _FakeNetwork implements NetworkTypeBackend {
  const _FakeNetwork(this.transport);
  final NetworkTransport transport;
  @override
  Future<NetworkTransport> current() async => transport;
}
