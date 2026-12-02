// 本轮逻辑修复的回归测试：音源档位降级、下载重下/删除竞态、已下载索引并发写、
// 体检报告映射与取消态、LX 档位回退。每个用例都只验证一个具体的错误分支。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/downloaded_library.dart';
import 'package:gt_listen/downloads.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/source_audit.dart';
import 'package:gt_listen/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'lx_fake_engine.dart';

const SourceSpec _spec = SourceSpec(
  id: 'fake',
  platform: '测试',
  name: '测试链路',
  desc: '',
  seed: 0,
  fetch: _neverFetch,
);

Future<String> _neverFetch(String rid) async =>
    throw StateError('不该走真实网络');

SourceRouter _router({MediaProbeFn? mediaProbe}) => SourceRouter(
  customSpecs: const <SourceSpec>[_spec],
  mediaProbe: mediaProbe,
);

BookAudio _book(String bookId, int count) => BookAudio(
  id: bookId,
  albumId: 1,
  title: '测试书',
  artist: '测试员',
  total: count,
  cover: '',
  palette: CoverPalette.fallback,
  episodes: [
    for (var i = 1; i <= count; i++)
      Episode(index: i, rid: '$bookId-r$i', name: '第$i回', duration: 60),
  ],
);

AppState _state(String bookId, {int count = 3}) {
  final state = AppState();
  state.db[bookId] = _book(bookId, count);
  state.dbReady = true;
  state.setBook(bookId);
  return state;
}

Future<void> _markCached(String bookId, String rid) async {
  final file = await AudioCache.fileFor(bookId, rid);
  await file.writeAsBytes(
    List<int>.filled(AudioCache.minBytes + 16, 3),
    flush: true,
  );
  await AudioCache.markDone(file);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('SourceRouter 档位降级', () {
    test('诚实降级到 320K 的 MP3 不再被 FLAC 判据拒绝', () async {
      final spec = SourceSpec(
        id: 'downgrade',
        platform: '测试',
        name: '降级链',
        desc: '',
        seed: 10,
        fetch: (rid) async => 'https://cdn/$rid.mp3',
        fetchQuality: (rid, q) async => SourceLink(
          'https://cdn/$rid.mp3',
          quality: MusicQuality.k320,
        ),
        fetchExact: (rid, q) async =>
            SourceLink('https://cdn/$rid.mp3', quality: q),
      );
      final router = SourceRouter(
        customSpecs: [spec],
        mediaProbe: (url, headers) async => const MediaProbe(
          bytes: 9_000_000,
          format: 'mp3',
          bitrate: 320,
        ),
      );
      addTearDown(router.dispose);

      final hit = await router.resolve(
        'rid',
        forceRefresh: true,
        quality: MusicQuality.flac,
      );
      expect(hit.quality, MusicQuality.k320);
      expect(hit.url, contains('.mp3'));

      // exact=true 仍按请求档严格核对，谎报 flac 的 mp3 必须判失败。
      final strict = await router.probeSource(
        spec,
        'rid',
        quality: MusicQuality.flac,
        exact: true,
      );
      expect(strict.ok, isFalse);
      expect(strict.error, contains('档位不符'));
    });

    test('谎报无损的 MP3 即使 exactQuality=false 也仍被拒绝', () async {
      final router = SourceRouter(
        customSpecs: [
          SourceSpec(
            id: 'liar',
            platform: '测试',
            name: '谎报链',
            desc: '',
            seed: 10,
            fetch: (rid) async => 'https://cdn/$rid.mp3',
            fetchQuality: (rid, q) async =>
                SourceLink('https://cdn/$rid.mp3', quality: q),
          ),
        ],
        mediaProbe: (url, headers) async => const MediaProbe(
          bytes: 9_000_000,
          format: 'mp3',
          bitrate: 320,
        ),
      );
      addTearDown(router.dispose);
      await expectLater(
        router.resolve('rid', forceRefresh: true, quality: MusicQuality.flac),
        throwsA(
          predicate<Object>(
            (e) => e is SourceException && '$e'.contains('档位不符'),
          ),
        ),
      );
    });

    test('exactQuality=true 不复用普通在飞请求，也不命中降级缓存', () async {
      var calls = 0;
      final gate = Completer<SourceLink>();
      final spec = SourceSpec(
        id: 'exact',
        platform: '测试',
        name: '档位链',
        desc: '',
        seed: 10,
        fetch: (rid) async => 'https://cdn/$rid.flac',
        fetchQuality: (rid, quality) async {
          calls++;
          return gate.future;
        },
        fetchExact: (rid, quality) async {
          calls++;
          return SourceLink('https://cdn/$rid.flac', quality: quality);
        },
      );
      final router = SourceRouter(
        customSpecs: [spec],
        mediaProbe: (url, headers) async => const MediaProbe(
          bytes: 30_000_000,
          format: 'flac',
          bits: 24,
          sampleRate: 96000,
        ),
      );
      addTearDown(router.dispose);

      final loose = router.resolve('rid', quality: MusicQuality.flac);
      final strict = router.resolve(
        'rid',
        quality: MusicQuality.flac,
        exactQuality: true,
      );
      gate.complete(
        SourceLink('https://cdn/rid.mp3', quality: MusicQuality.k320),
      );
      await loose;
      await strict;
      expect(calls, 2, reason: '精确档与普通档不能共用在飞 Future');
    });

    test('0/N 的链路不排在未测试的 0/0 前面', () async {
      final router = SourceRouter(
        customSpecs: [
          SourceSpec(
            id: 'dead',
            platform: '测试',
            name: '全败',
            desc: '',
            seed: 100,
            fetch: (rid) async => throw const SourceException('挂了'),
          ),
          SourceSpec(
            id: 'fresh',
            platform: '测试',
            name: '未测',
            desc: '',
            seed: 1,
            fetch: (rid) async => 'https://cdn/$rid.mp3',
          ),
        ],
        byteProbe: (url) async => 30_000_000,
      );
      addTearDown(router.dispose);
      await router.init();
      router.markAudioFailed('dead', 'ignored', '挂了');
      expect(router.stat('dead').samples, 1);
      expect(router.order().first.id, 'fresh');
    });
  });

  group('DownloadManager', () {
    late Directory cacheDir;
    final activeManagers = <DownloadManager>[];

    setUp(() async {
      cacheDir = await Directory.systemTemp.createTemp('gt_logic_dl_');
      AudioCache.useDirectory(cacheDir);
    });

    tearDown(() async {
      AudioCache.useDirectory(null);
      if (await cacheDir.exists()) await cacheDir.delete(recursive: true);
    });

    test('startSingle 缓存被删后可以重下，文件还在时不重复请求', () async {
      final state = _state('b1');
      const size = AudioCache.minBytes + 128;
      final fetches = <String>[];
      final manager = DownloadManager(
        state: state,
        sources: _router(),
        resolve: (rid, {exclude}) async =>
            Resolved('https://cdn/$rid', _spec, 1),
        fetch: (uri, headers, part, canceled, [onProgress]) async {
          fetches.add(uri.pathSegments.last);
          await part.writeAsBytes(List<int>.filled(size, 1), flush: true);
          return size;
        },
      );
      activeManagers.add(manager);

      await manager.startSingle(bookId: 'b1', rid: 'b1-r1', title: '第一回');
      expect(fetches, <String>['b1-r1']);
      await manager.startSingle(bookId: 'b1', rid: 'b1-r1', title: '第一回');
      expect(fetches, hasLength(1));

      await AudioCache.drop(await AudioCache.fileFor('b1', 'b1-r1'));
      await manager.startSingle(bookId: 'b1', rid: 'b1-r1', title: '第一回');
      expect(fetches, <String>['b1-r1', 'b1-r1']);
      expect(await AudioCache.ready('b1', 'b1-r1'), isNotNull);
    });

    test('deleteTasks 让排队任务 settled，跑着的任务取消收尾后才删文件', () async {
      final state = _state('b1');
      final entered = Completer<void>();
      final gate = Completer<void>();
      const size = AudioCache.minBytes + 128;
      final manager = DownloadManager(
        state: state,
        sources: _router(),
        resolve: (rid, {exclude}) async =>
            Resolved('https://cdn/$rid', _spec, 1),
        fetch: (uri, headers, part, canceled, [onProgress]) async {
          if (uri.pathSegments.last == 'b1-r1') {
            entered.complete();
            await gate.future;
            if (canceled()) return 0;
          }
          if (canceled()) return 0;
          await part.writeAsBytes(List<int>.filled(size, 1), flush: true);
          return size;
        },
      );
      activeManagers.add(manager);

      final active = manager.start('b1');
      addTearDown(manager.dispose);
      await entered.future.timeout(const Duration(seconds: 2));
      final queued = manager.start('b2');
      final queuedTask = manager.taskOf('b2')!;
      gate.complete();
      await manager.deleteTasks(<String>['b2']);
      await queued.timeout(const Duration(seconds: 2));
      expect(queuedTask.running, isFalse);
      expect(manager.taskOf('b2'), isNull);
      await active;

      // 第二只 manager：卡住的取链忽略 cancel，验证 deleteTasks 等它收尾。
      final gate2 = Completer<void>();
      final entered2 = Completer<void>();
      final manager2 = DownloadManager(
        state: _state('c1'),
        sources: _router(),
        resolve: (rid, {exclude}) async =>
            Resolved('https://cdn/$rid', _spec, 1),
        fetch: (uri, headers, part, canceled, [onProgress]) async {
          entered2.complete();
          await gate2.future;
          return 0;
        },
      );
      addTearDown(manager2.dispose);
      final active2 = manager2.start('c1');
      await entered2.future.timeout(const Duration(seconds: 2));
      await _markCached('c1', 'c1-r2');
      var deleteDone = false;
      final deleting = manager2.deleteTasks(<String>['c1']).whenComplete(() {
        deleteDone = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(deleteDone, isFalse, reason: '取链没收尾时不能先删文件');
      expect(await AudioCache.ready('c1', 'c1-r2'), isNotNull);
      gate2.complete();
      await deleting.timeout(const Duration(seconds: 2));
      await active2;
      expect(await AudioCache.ready('c1', 'c1-r2'), isNull);
      expect(manager2.taskOf('c1'), isNull);
    });
  });

  group('DownloadedLibraryStore', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('并发 record 不丢条目', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = DownloadedLibraryStore(preferences: prefs);
      await Future.wait([
        for (var i = 0; i < 12; i++)
          store.record(
            DownloadedEntry(
              bookId: 'b',
              rid: 'r$i',
              title: '第$i首',
              downloadedAtMs: i,
            ),
          ),
      ]);
      final persisted = prefs.getStringList(DownloadedLibraryStore.prefsKey);
      expect(persisted, hasLength(12));
      final rids = persisted!
          .map(
            (s) => DownloadedEntry.fromJson(
              Map<String, dynamic>.from(jsonDecode(s) as Map),
            ),
          )
          .map((e) => e.rid);
      expect(rids, containsAll(List<String>.generate(12, (i) => 'r$i')));
    });

    test('冷启动 deleteEntry 不会用空索引覆盖磁盘', () async {
      final prefs = await SharedPreferences.getInstance();
      final seed = DownloadedLibraryStore(preferences: prefs);
      for (final rid in const <String>['keep', 'drop']) {
        await seed.record(
          DownloadedEntry(bookId: 'b', rid: rid, downloadedAtMs: 1),
        );
      }
      final cold = DownloadedLibraryStore(preferences: prefs);
      await cold.deleteEntry(
        const DownloadedEntry(bookId: 'b', rid: 'drop', downloadedAtMs: 1),
      );
      final persisted = prefs.getStringList(DownloadedLibraryStore.prefsKey);
      expect(persisted, hasLength(1));
      expect(
        DownloadedEntry.fromJson(
          Map<String, dynamic>.from(jsonDecode(persisted!.single) as Map),
        ).rid,
        'keep',
      );
    });
  });

  group('SourceAudit', () {
    SourceAuditRow row(String groupId, String sourceId, {bool ok = true}) =>
        SourceAuditRow(
          groupId: groupId,
          group: groupId,
          sourceId: sourceId,
          sourceName: sourceId,
          tier: 'FLAC',
          ok: ok,
          bytes: 20_000_000,
        );

    test('QQ 的 LX 行映射成 lx-tx，自定义分组仍是 lx-<id>', () {
      final report = SourceAuditReport(
        startedAt: DateTime(2026),
        complete: true,
        rows: <SourceAuditRow>[row('qq', 'lx-ikun'), row('wy', 'lx-ikun')],
      );
      expect(report.specRanking, contains('lx-tx'));
      expect(report.specRanking, contains('lx-wy'));
      expect(report.specRanking, isNot(contains('lx-qq')));
    });

    test('取消/未完成的报告不报死源，也不判死脚本', () async {
      final service = SourceAuditService();
      final report = SourceAuditReport(
        startedAt: DateTime(2026),
        complete: false,
        cancelled: true,
        rows: <SourceAuditRow>[
          row('wy', 'a', ok: false),
          row('wy', 'lx-ikun', ok: false),
        ],
      );
      await service.loadReportForTest(report);
      expect(service.deadSourceIds, isEmpty);
      expect(
        service.deadLxScripts(<LxScript>[
          LxScript.parse('/* @name ikun\n * @author a */\n// x')!,
        ]),
        isEmpty,
      );
    });
  });

  group('LX 档位回退', () {
    test('quality=null 时沿 ladder 退到脚本支持的档', () async {
      final engine = FakeEngine(
        sources: const <String, Object?>{
          'wy': {'actions': ['musicUrl'], 'qualitys': ['128k']},
        },
      );
      final script =
          LxScript.parse('/* @name low\n * @author local */\n// body')!;
      final hub = LxSourceHub(
        scripts: <LxScript>[script],
        engineFactory: (onMessage) => engine..onMessage = onMessage,
        preload: '',
      );
      addTearDown(hub.dispose);
      final link = await hub.musicUrl(lxSource: 'wy', rid: 'wy:1');
      expect(link.quality, MusicQuality.k128);
      final info = engine.requests.single['info']! as Map;
      expect(info['type'], '128k');
    });
  });
}
