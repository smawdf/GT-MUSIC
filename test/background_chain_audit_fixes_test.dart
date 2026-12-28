import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/active_lyric_controller.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/audio_crossfade.dart';
import 'package:gt_listen/core/anim_scope.dart';
import 'package:gt_listen/downloads.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/network_type.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _HangingDeck implements CrossfadeDeck {
  _HangingDeck({required this.hangPrepare});

  final bool hangPrepare;
  bool disposed = false;
  int stopCalls = 0;
  int prepareCalls = 0;

  @override
  Future<void> prepare(String url, [Map<String, String>? headers]) {
    prepareCalls++;
    if (hangPrepare) return Completer<void>().future;
    return Future<void>.value();
  }

  @override
  Future<void> setVolume(double v) async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }

  @override
  Duration get position => Duration.zero;

  @override
  Duration? get duration => const Duration(minutes: 3);

  @override
  bool get playing => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    appInForeground.value = true;
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    appInForeground.value = true;
    acquireResolveLockOverride = null;
    releaseResolveLockOverride = null;
  });

  test('CrossfadeController prepareNext 超时不死锁，并回收坏副轨让下一次成功', () async {
    var created = 0;
    late _HangingDeck firstDeck;
    late _HangingDeck secondDeck;
    final controller = CrossfadeController(
      prepareTimeout: const Duration(milliseconds: 60),
      deckFactory: () {
        created++;
        if (created == 1) {
          firstDeck = _HangingDeck(hangPrepare: true);
          return firstDeck;
        }
        secondDeck = _HangingDeck(hangPrepare: false);
        return secondDeck;
      },
    );
    addTearDown(controller.dispose);

    await controller.prepareNext(
      'b1:2',
      const CrossfadeSource('https://example.com/stuck.mp3'),
    );
    expect(controller.isPrepared, isFalse);
    expect(firstDeck.disposed, isTrue);

    // 坏副轨已自动淘汰，下一次 prepareNext 不被死锁且正常成功。
    await controller.prepareNext(
      'b1:3',
      const CrossfadeSource('https://example.com/ok.mp3'),
    );
    expect(controller.isPreparedFor('b1:3'), isTrue);
    expect(secondDeck.prepareCalls, 1);
  });

  test('ActiveLyricController 退后台切歌延后网络拉词、停切行定时器，回前台立刻补拉并对齐', () async {
    var neteaseCalls = 0;
    final ctrl = ActiveLyricController(
      chain: const <LyricFetcher>[],
      neteaseLoader: (id) async {
        neteaseCalls++;
        return LyricParser.parse(
          '[00:00.00]第一句\n[00:05.00]第二句\n[00:10.00]第三句',
        );
      },
    );
    addTearDown(ctrl.dispose);

    // 退后台后再切到一首无缓存的新歌：不该在后台拉网。
    appInForeground.value = false;
    ctrl.setPlaying(true);
    ctrl.bindTrack(
      rid: 'wy:99887766',
      title: '后台切歌测试曲',
      artist: '测试歌手',
      duration: const Duration(minutes: 3),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(neteaseCalls, 0);

    // 后台进度推进到 6 秒；仍不触发网络拉词。
    ctrl.setPosition(const Duration(seconds: 6));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(neteaseCalls, 0);

    // 回到前台：立刻补拉，并按 6 秒位置对齐到第 2 句（index == 1）。
    appInForeground.value = true;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(neteaseCalls, 1);
    expect(ctrl.value.lrc.lines.length, 3);
    expect(ctrl.value.activeIndex, 1);
  });

  test('DownloadManager 多任务连续下载时，首个完成不用 done 覆写进行中的通知，后台申请保活锁', () async {
    final tmpDir = await Directory.systemTemp.createTemp('gt_dl_audit_test_');
    AudioCache.useDirectory(tmpDir);
    addTearDown(() async {
      AudioCache.useDirectory(null);
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    final notifyCalls = <String>[];
    const dlChannel = MethodChannel('com.yg.gt_listen/downloads');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(dlChannel, (call) async {
          notifyCalls.add(call.method);
          return true;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(dlChannel, null);
    });

    var lockAcquires = 0;
    var lockReleases = 0;
    acquireResolveLockOverride = (_) async => lockAcquires++;
    releaseResolveLockOverride = () async => lockReleases++;

    final state = AppState();
    final ep1 = Episode(index: 1, rid: 't1', name: '第1回', duration: 60);
    final ep2 = Episode(index: 1, rid: 't2', name: '第1回', duration: 60);
    state.adoptRemote(BookAudio(
      id: 'b1',
      albumId: 1,
      title: '书一',
      artist: '作者',
      total: 1,
      cover: '',
      palette: null,
      episodes: <Episode>[ep1],
    ));
    state.adoptRemote(BookAudio(
      id: 'b2',
      albumId: 2,
      title: '书二',
      artist: '作者',
      total: 1,
      cover: '',
      palette: null,
      episodes: <Episode>[ep2],
    ));

    final spec = SourceSpec(
      id: 'mock',
      platform: 'test',
      name: 'Mock',
      desc: 'mock',
      seed: 100,
      fetch: (rid) async => 'https://example.com/$rid.mp3',
    );
    final router = SourceRouter();
    final secondGate = Completer<void>();
    final manager = DownloadManager(
      state: state,
      sources: router,
      resolve: (rid, {exclude}) async =>
          Resolved('https://example.com/$rid.mp3', spec, 1),
      fetch: (uri, headers, part, canceled, [onProgress]) async {
        if (uri.path.contains('t2')) {
          await secondGate.future;
        }
        final bytes = List<int>.filled(AudioCache.minBytes + 16, 1);
        await part.writeAsBytes(bytes, flush: true);
        return bytes.length;
      },
    );
    addTearDown(() {
      manager.dispose();
      router.dispose();
      state.dispose();
    });

    appInForeground.value = false;
    final f1 = manager.start('b1');
    final f2 = manager.start('b2');
    await f1;

    // 第一本下完时第二本仍在队列/下载中：绝不能提前发 done 覆盖掉 ongoing 通知。
    expect(notifyCalls.contains('done'), isFalse);

    secondGate.complete();
    await f2;
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // 两本全部完成后才发 done，且后台下载期间两次获取/释放保活锁成对。
    expect(notifyCalls.last, 'done');
    expect(lockAcquires, 2);
    expect(lockReleases, 2);
  });
}
