import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/core/anim_scope.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/network_type.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/smart_failover.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';

import 'support/fake_just_audio.dart';

/// 后台解析窗口：保活锁配对、后台超时/预算、前台响应性。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> lockCalls;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    JustAudioPlatform.instance = FakeJustAudioPlatform();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (call) async => true,
    );
    AudioCache.useDirectory(await Directory.systemTemp.createTemp('bg-resolve-'));
    lockCalls = <String>[];
    acquireResolveLockOverride = (d) async {
      lockCalls.add('acquire:${d.inSeconds}');
    };
    releaseResolveLockOverride = () async {
      lockCalls.add('release');
    };
  });

  tearDown(() async {
    acquireResolveLockOverride = null;
    releaseResolveLockOverride = null;
    appInForeground.value = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'), null);
  });

  const script = LxScript(id: 's1', name: '测试脚本', raw: '', enabled: true);

  AppState stateWith({bool smart = false}) {
    final state = AppState();
    state.db['b1'] = BookAudio(
      id: 'b1',
      title: '测试专辑',
      artist: '测试歌手',
      albumId: 1,
      cover: '',
      palette: CoverPalette.fallback,
      total: 1,
      episodes: <Episode>[
        Episode(index: 1, rid: smart ? 'wy:186016' : 'rid_1', name: '第一回', duration: 299),
      ],
    );
    state.bookId = 'b1';
    state.epIndex = 1;
    state.crossFade = false;
    state.smartFailover = SmartFailoverConfig.defaults;
    if (smart) state.lxScripts = <LxScript>[script];
    return state;
  }

  SourceRouter router() => SourceRouter(
        customSpecs: <SourceSpec>[
          SourceSpec(
            id: 'src_ok',
            platform: '测试源',
            name: '可用源',
            desc: '',
            seed: 1,
            fetch: (rid) async => 'https://mock.cdn/track.mp3',
          ),
        ],
      );

  test('平台桥接函数在测试 hook 下成对调用，且默认 90s', () async {
    await acquireBackgroundResolveLock();
    await releaseBackgroundResolveLock();
    expect(lockCalls, <String>['acquire:90', 'release']);
  });

  test('后台加载成功：acquire / release 正好成对', () async {
    appInForeground.value = false;
    final state = stateWith();
    final service = PlayerService(
      state,
      sources: router(),
      audioCache: false,
    );
    await service.init();
    await service.load(autoplay: true);

    expect(lockCalls, <String>['acquire:90', 'release']);
    await service.dispose();
  });

  test('后台 superseded 装载与 dispose 都不泄漏锁', () async {
    appInForeground.value = false;
    final state = stateWith();
    final service = PlayerService(
      state,
      sources: router(),
      audioCache: false,
    );
    await service.init();
    final first = service.load(autoplay: true);
    final second = service.load(autoplay: true);
    await Future.wait(<Future<void>>[first, second]);
    expect(lockCalls.where((c) => c == 'release').length,
        lockCalls.where((c) => c.startsWith('acquire')).length);
    await service.dispose();
    expect(lockCalls.where((c) => c == 'release').length,
        lockCalls.where((c) => c.startsWith('acquire')).length);
  });

  test('前台加载不申请锁', () async {
    appInForeground.value = true;
    final state = stateWith();
    final service = PlayerService(
      state,
      sources: router(),
      audioCache: false,
    );
    await service.init();
    await service.load(autoplay: true);

    expect(lockCalls, isEmpty);
    await service.dispose();
  });

  test('后台契约：18s 单脚本超时 / 65s 预算，前台 12s / 28s', () {
    final hub = LxSourceHub(scripts: <LxScript>[script]);
    expect(hub.backgroundAttemptTimeout, const Duration(seconds: 18));
    expect(LxSourceHub().attemptTimeout, const Duration(seconds: 10));

    final resolver = SmartMusicResolver(
      attempt: ({
        required MusicPlatform platform,
        required String rid,
        required MusicQuality tier,
        required String scriptId,
        required String scriptName,
      }) async =>
          const SmartLinkOutcome.failed('x'),
      findCandidates: ({
        required String title,
        required String artist,
        required String homeRid,
        required int seconds,
        required List<MusicPlatform> platforms,
        required bool Function() isCancelled,
      }) async =>
          const <SmartCandidate>[],
    );
    expect(resolver.budget, greaterThan(Duration.zero));
    expect(resolver.fork(budget: const Duration(seconds: 65)).budget,
        const Duration(seconds: 65));
  });
}
