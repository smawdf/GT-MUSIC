import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/core/anim_scope.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/player.dart';

import 'player_service_test.dart' show FakeJustAudioPlatform;

/// 少量音乐单曲 fixture：rid 带 wy: 前缀，才能作为合法 musicSeed。
BookAudio _track(int id) => BookAudio(
      id: 'wy:$id',
      title: 'Track $id',
      artist: 'Fixture artist',
      albumId: id,
      cover: '',
      palette: CoverPalette.fallback,
      total: 1,
      episodes: [
        Episode(index: 1, rid: 'wy:$id', name: 'Track $id', duration: 240),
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
    cacheRoot = await Directory.systemTemp.createTemp('gt-artist-queue-');
    AudioCache.useDirectory(cacheRoot);
    appInForeground.value = true;
  });

  tearDown(() async {
    AudioCache.useDirectory(null);
    if (await cacheRoot.exists()) await cacheRoot.delete(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  AppState stateWith(List<BookAudio> tracks) {
    final state = AppState();
    state.adoptMany(tracks);
    state.crossFade = false;
    state.preloadAhead = 0;
    return state;
  }

  PlayerService serviceFor(AppState state, {required bool Function() offline}) {
    final router = SourceRouter(
      byteProbe: (_) async => 10 << 20,
      customSpecs: [
        SourceSpec(
          id: 'fixture',
          platform: 'fixture',
          name: 'fixture',
          desc: '',
          seed: 100,
          fetch: (rid) async {
            resolutions.add(rid);
            if (offline()) throw const SocketException('offline fixture');
            return 'https://mock.cdn/$rid.mp3';
          },
        ),
      ],
    );
    final service = PlayerService(state, sources: router, audioCache: false);
    service.isMusic = () => true;
    service.crossSourceEnabled = false;
    addTearDown(service.dispose);
    return service;
  }

  /// 队列里有歌、当前歌解析失败：让失败态next()走 _advanceAfterError。
  Future<(AppState, PlayerService)> failedQueue(
    List<int> ids, {
    required String failing,
    required int current,
  }) async {
    final all = <BookAudio>[
      for (final id in {...ids, 901, 902, 903}) _track(id),
    ];
    final state = stateWith(all);
    state.queue.setList(
      [for (final id in ids) QueueItem('wy:$id', 1)],
      startAt: ids.indexOf(current),
      repeat: RepeatMode.off,
    );
    state.bookId = 'wy:$current';
    state.epIndex = 1;
    final service = serviceFor(state, offline: () => state.bookId == failing);
    await service.init();
    await service.load();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(service.lastError, isNotNull, reason: 'fixture 必须先进入失败态');
    return (state, service);
  }

  List<String> ids(AppState state) =>
      state.queue.items.map((item) => item.bookId).toList();

  test('队尾解析失败：手动/自动 next 都不得用 musicSeed 覆盖多曲艺术家队列', () async {
    for (final auto in [false, true]) {
      final (state, service) = await failedQueue(
        [1, 2],
        failing: 'wy:2',
        current: 2,
      );
      final seeds = [_track(901), _track(902), _track(903)];
      state.adoptMany(seeds);
      state.setMusicSeed(seeds);

      await service.next(auto: auto);

      expect(ids(state), ['wy:1', 'wy:2']);
      expect(
        ['wy:901', 'wy:902', 'wy:903'],
        isNot(contains(state.bookId)),
        reason: 'auto=$auto：绝不能跳到首页推荐列表',
      );
      expect(resolutions, isNot(contains('wy:901')));
    }
  });

  test('队列中途解析失败：autoNextOnError 时只在艺术家队列内推进', () async {
    final all = <BookAudio>[
      for (final id in [1, 2, 3, 901, 902]) _track(id),
    ];
    final state = stateWith(all);
    state.queue.setList(
      [for (final id in [1, 2, 3]) QueueItem('wy:$id', 1)],
      startAt: 0,
      repeat: RepeatMode.off,
    );
    state.bookId = 'wy:1';
    state.epIndex = 1;
    state.setMusicSeed([_track(901), _track(902)]);
    state.smartFailover = state.smartFailover.copyWith(autoNextOnError: true);
    final service = serviceFor(state, offline: () => state.bookId == 'wy:1');
    await service.init();
    await service.load(autoplay: true);
    // 等待 _scheduleAutoNext 的 350ms 延时自动跳到下一首。
    await Future<void>.delayed(const Duration(milliseconds: 500));

    expect(state.bookId, 'wy:2');
    expect(ids(state), ['wy:1', 'wy:2', 'wy:3']);
    expect(resolutions, isNot(contains('wy:901')));
    expect(service.lastError, isNull);
  });

  test('冷启动单曲队列仍会由 next() 提升 musicSeed', () async {
    final seed = [_track(50), _track(901), _track(902)];
    final state = stateWith(seed);
    state.bookId = 'wy:50';
    state.epIndex = 1;
    state.queue.setSingle('wy:50', 1);
    state.setMusicSeed(seed);
    final service = serviceFor(state, offline: () => false);
    await service.init();
    await service.load();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    await service.next();

    expect(state.bookId, 'wy:901');
    expect(ids(state), ['wy:50', 'wy:901', 'wy:902']);
  });

  test('点单曲歌手：setSingle 先清掉旧歌单，再 setBook 不 resurrect', () async {
    final state = stateWith([
      _track(10),
      _track(20),
      _track(30),
    ]);
    state.queue.setList(
      [for (final id in [10, 20, 30]) QueueItem('wy:$id', 1)],
      startAt: 0,
    );
    expect(ids(state), ['wy:10', 'wy:20', 'wy:30']);

    state.queue.setSingle('wy:20', 1);
    state.setBook('wy:20');

    expect(ids(state), ['wy:20']);
    expect(state.queue.hasMultiple, isFalse);
  });
}
