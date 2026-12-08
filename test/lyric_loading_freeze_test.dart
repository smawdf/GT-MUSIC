import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';

import 'lx_fake_engine.dart';
import 'player_service_test.dart' show FakeJustAudioPlatform;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeJustAudioPlatform fakePlatform;
  late Directory cacheDirectory;
  const audioSessionChannel = MethodChannel('com.ryanheise.audio_session');

  setUp(() async {
    cacheDirectory = await Directory.systemTemp.createTemp('gt-lyric-freeze-');
    clearLyricFallbackCache();
    AudioCache.useDirectory(cacheDirectory);
    SharedPreferences.setMockInitialValues({});
    fakePlatform = FakeJustAudioPlatform();
    JustAudioPlatform.instance = fakePlatform;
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

  AppState createTestState({
    String rid = 'rid_1',
    int total = 1,
    int duration = 200,
  }) {
    final state = AppState();
    state.db['b1'] = BookAudio(
      id: 'b1',
      title: '白眉大侠',
      artist: '单田芳',
      albumId: 100,
      cover: '',
      palette: CoverPalette.fallback,
      total: total,
      episodes: [
        Episode(index: 1, rid: rid, name: '第1回', duration: duration),
      ],
    );
    state.bookId = 'b1';
    state.epIndex = 1;
    state.crossFade = false;
    state.preloadAhead = 0;
    return state;
  }

  SourceRouter routerFor(String rid,
      {Completer<String>? slow, List<String>? calls, String? id}) {
    return SourceRouter(
      byteProbe: (_) async => 4 << 20,
      customSpecs: [
        SourceSpec(
          id: id ?? 'src_test',
          platform: '测试源',
          name: '主源',
          desc: 'desc',
          seed: 100,
          accepts: (r) => r == rid,
          fetch: (r) async {
            calls?.add(r);
            if (slow != null) return slow.future;
            return 'https://mock.cdn/$r.mp3';
          },
        ),
      ],
    );
  }

  Future<PlayerService> boot(AppState state, SourceRouter router,
      {LxSourceHub? lxHub}) async {
    final service = PlayerService(
      state,
      sources: router,
      audioCache: false,
      lxHub: lxHub,
    );
    service.isMusic = () => true;
    service.crossSourceEnabled = false;
    await service.init();
    addTearDown(service.dispose);
    return service;
  }

  test('慢速取链时乐观播放、缓冲冻结歌词，就绪后解冻', () async {
    final lrc = LyricParser.parse('[00:00.01]第一句\n[00:00.04]第二句\n[00:01.00]第三句');
    await findLyrics(
      const LyricQuery(
        title: '白眉大侠',
        artist: '单田芳',
        album: '',
        duration: Duration(seconds: 200),
        neteaseId: 101,
      ),
      netease: (_) async => lrc,
    );
    final state = createTestState(rid: 'wy:101', total: 1, duration: 200);
    state.setBook('b1', ep: 1);
    final slow = Completer<String>();
    final service = await boot(state, routerFor('wy:101', slow: slow));

    final loading = service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(state.playing, isTrue);
    expect(state.buffering, isTrue);
    expect(state.activeLyrics.value.lrc.isNotEmpty, isTrue);
    expect(state.activeLyrics.value.playing, isFalse);

    // 即使等超过首两句歌词时间，音频未出声前歌词切行定时器也被冻住不会抢跑。
    final before = state.activeLyrics.value.activeIndex;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(state.activeLyrics.value.activeIndex, before);

    fakePlatform.urlDurations['https://mock.cdn/wy:101.mp3'] =
        const Duration(seconds: 200);
    slow.complete('https://mock.cdn/wy:101.mp3');
    await loading;
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(state.buffering, isFalse);
    expect(state.activeLyrics.value.playing, isTrue);
  });

  test('装载失败与装载中暂停都会复位 buffering', () async {
    final state = createTestState();
    final slow = Completer<String>();
    final service = await boot(state, routerFor('rid_1', slow: slow));

    final failing = service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(state.buffering, isTrue);
    slow.completeError(const SocketException('boom'));
    await failing;
    expect(service.lastError, isNotNull);
    expect(state.buffering, isFalse);

    final slow2 = Completer<String>();
    final service2 = await boot(state, routerFor('rid_1', slow: slow2));
    final pending = service2.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(state.buffering, isTrue);
    await service2.pause();
    expect(state.buffering, isFalse);
    slow2.complete('https://mock.cdn/rid_1.mp3');
    await pending;
  });

  test('smartEligible：已知能力全不支持 wy 时不走智能换源', () async {
    final state = createTestState(rid: 'wy:1');
    state.musicQualitySpec = 'wy:128k';
    final script = LxScript.parse(
      '/* @name fake\n * @author t */\n// body',
    )!;
    state.lxScripts = <LxScript>[script];
    final engine = FakeEngine(sources: const <String, Object?>{
      'tx': <String, Object?>{
        'actions': <String>['musicUrl'],
        'qualitys': <String>['128k'],
      },
    });
    final hub = LxSourceHub(
      scripts: <LxScript>[script],
      engineFactory: (onMessage) => engine..onMessage = onMessage,
      preload: '// preload',
    );
    await hub.probe(script);
    final service = await boot(state, routerFor('wy:1'), lxHub: hub);

    // Regression: enabled is List<LxScript>; containsKey(script) was always
    // false, so this guard never fired and smart failover hijacked the track.
    expect(hub.known[script.id], isNotNull);
    expect(service.smartEligible('wy:1'), isFalse);
  });

  test('智能换源失败后回退内置 wy.ikun，且不重跑 lx- 脚本', () async {
    final state = createTestState(rid: 'wy:1');
    state.musicQualitySpec = 'wy:128k';
    final script = LxScript.parse(
      '/* @name fake\n * @author t */\n// body',
    )!;
    state.lxScripts = <LxScript>[script];
    final engine = FakeEngine(
      sources: const <String, Object?>{
        'wy': <String, Object?>{
          'actions': <String>['musicUrl'],
          'qualitys': <String>['128k'],
        },
      },
      failOn: <String>{'128k'},
    );
    final hub = LxSourceHub(
      scripts: <LxScript>[script],
      engineFactory: (onMessage) => engine..onMessage = onMessage,
      preload: '// preload',
    );
    final builtInCalls = <String>[];
    final lxRouterCalls = <String>[];
    fakePlatform.urlDurations['https://mock.cdn/builtin.mp3'] =
        const Duration(seconds: 200);
    final router = SourceRouter(
      byteProbe: (_) async => 4 << 20,
      customSpecs: [
        SourceSpec(
          id: 'lx-wy',
          platform: '网易云',
          name: '脚本路由',
          desc: '',
          seed: 200,
          accepts: (rid) => rid.startsWith('wy:'),
          fetch: (rid) async {
            lxRouterCalls.add(rid);
            return 'https://mock.cdn/lx-dup.mp3';
          },
        ),
        SourceSpec(
          id: 'wy.ikun',
          platform: '网易云',
          name: '内置兜底',
          desc: '',
          seed: 100,
          accepts: (rid) => rid.startsWith('wy:'),
          fetch: (rid) async {
            builtInCalls.add(rid);
            return 'https://mock.cdn/builtin.mp3';
          },
        ),
      ],
    );
    final service = await boot(state, router, lxHub: hub);

    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(engine.requests, isNotEmpty);
    expect(lxRouterCalls, isEmpty);
    expect(builtInCalls, <String>['wy:1']);
    expect(service.lastError, isNull);
    expect(state.buffering, isFalse);
  });
}

