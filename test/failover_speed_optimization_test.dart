import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/cross_source.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/preload.dart';
import 'package:gt_listen/smart_failover.dart';
import 'package:gt_listen/source.dart';

import 'lx_fake_engine.dart';

// ── helpers ──────────────────────────────────────────────────────────────────
const _sA = LxScriptRef(id: 'a', name: 'A');

SmartFailoverRequest _req(
  String rid,
  SmartFailoverConfig cfg,
  List<LxScriptRef> scripts, {
  bool Function()? isCancelled,
}) =>
    SmartFailoverRequest(
      title: 'Song',
      artist: 'Artist',
      rid: rid,
      wanted: MusicQuality.master,
      config: cfg,
      scripts: scripts,
      isCancelled: isCancelled,
    );

SmartLinkOutcome _ok(String url) => SmartLinkOutcome(
      url: url,
      actual: MusicQuality.master,
      bytes: 1024,
    );

SmartFailoverConfig _cfg({
  List<FallbackStrategy>? order,
  bool crossPlatform = false,
  bool crossScript = false,
  QualityFallbackMode qualityMode = QualityFallbackMode.off,
}) =>
    SmartFailoverConfig(
      strategyOrder: order ?? const <FallbackStrategy>[],
      crossPlatform: crossPlatform,
      crossScript: crossScript,
      qualityMode: qualityMode,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 1 ── shared cache / fork / invalidateHit ─────────────────────────────────
  group('SmartMusicResolver 跨轮共享缓存', () {
    test('fork() 解析一次后父实例秒回缓存，invalidateHit 后重新解析', () async {
      var attempts = 0;
      final resolver = SmartMusicResolver(
        attempt: ({required platform, required rid, required tier, required scriptId, required scriptName}) async {
          attempts++;
          return _ok('http://x/$rid');
        },
        findCandidates: ({required title, required artist, required homeRid, required seconds, required platforms, required isCancelled}) async =>
            const <SmartCandidate>[],
        enableResultCache: true,
      );
      final fork = resolver.fork();
      final cfg = _cfg();
      final request = _req('qq:cache', cfg, <LxScriptRef>[_sA]);

      final first = await fork.resolve(request);
      expect(first.url, 'http://x/qq:cache');

      final sw = Stopwatch()..start();
      final second = await resolver.resolve(request);
      sw.stop();
      expect(second.url, first.url);
      expect(sw.elapsedMilliseconds, lessThan(20));
      expect(attempts, 1);

      resolver.invalidateHit('qq:cache');
      await resolver.resolve(request);
      expect(attempts, 2);
    });
  });

  // 2 ── single-flight ───────────────────────────────────────────────────────
  group('SmartMusicResolver 单飞合并', () {
    test('父与 fork 并发 resolve 同曲：底层只调用一次，两份都拿到同一 hit', () async {
      var attempts = 0;
      final resolver = SmartMusicResolver(
        attempt: ({required platform, required rid, required tier, required scriptId, required scriptName}) async {
          attempts++;
          await Future<void>.delayed(const Duration(milliseconds: 80));
          return _ok('http://x/single');
        },
        findCandidates: ({required title, required artist, required homeRid, required seconds, required platforms, required isCancelled}) async =>
            const <SmartCandidate>[],
        enableResultCache: true,
      );
      final fork = resolver.fork();
      final request = _req('qq:single', _cfg(), <LxScriptRef>[_sA]);

      final results = await Future.wait(<Future<SmartHit>>[
        resolver.resolve(request),
        fork.resolve(request),
      ]);
      expect(attempts, 1);
      expect(results[0].url, results[1].url);
    });

    test('一个 waiter 取消后另一个仍成功', () async {
      var attempts = 0;
      final resolver = SmartMusicResolver(
        attempt: ({required platform, required rid, required tier, required scriptId, required scriptName}) async {
          attempts++;
          await Future<void>.delayed(const Duration(milliseconds: 60));
          return _ok('http://x/cancel');
        },
        findCandidates: ({required title, required artist, required homeRid, required seconds, required platforms, required isCancelled}) async =>
            const <SmartCandidate>[],
        enableResultCache: true,
      );
      final cfg = _cfg();
      final request = _req('qq:cancel', cfg, <LxScriptRef>[_sA]);
      final cancelled = _req('qq:cancel', cfg, <LxScriptRef>[_sA], isCancelled: () => true);

      final cancelledFuture = resolver.resolve(cancelled).then(
        (_) => 'unexpected',
        onError: (Object _) => 'cancelled',
      );
      final good = await resolver.resolve(request);
      expect(await cancelledFuture, 'cancelled');
      expect(good.url, 'http://x/cancel');
      expect(attempts, 1);
    });
  });

  // 3 ── hedged racing ───────────────────────────────────────────────────────
  group('SmartMusicResolver 错峰对冲', () {
    test('慢脚本挂起时快脚本在 hedgeDelay 后胜出，远快于串行等待', () async {
      final attempted = <String>[];
      final cfg = _cfg(order: <FallbackStrategy>[FallbackStrategy.crossScript], crossScript: true);
      // primary 快失败，两个 backup 进入 crossScript race。
      final resolver = SmartMusicResolver(
        attempt: ({required platform, required rid, required tier, required scriptId, required scriptName}) async {
          attempted.add(scriptId);
          if (scriptId == 'a') return SmartLinkOutcome.failed('primary');
          if (scriptId == 'slow') {
            await Future<void>.delayed(const Duration(milliseconds: 1500));
            return SmartLinkOutcome.failed('slow');
          }
          await Future<void>.delayed(const Duration(milliseconds: 15));
          return _ok('http://x/fast');
        },
        findCandidates: ({required title, required artist, required homeRid, required seconds, required platforms, required isCancelled}) async =>
            const <SmartCandidate>[],
        hedgeDelay: const Duration(milliseconds: 50),
        maxRaceConcurrency: 2,
      );
      final sw = Stopwatch()..start();
      final hit = await resolver.resolve(
        _req('qq:hedge', cfg, <LxScriptRef>[_sA, const LxScriptRef(id: 'slow', name: 'Slow'), const LxScriptRef(id: 'fast', name: 'Fast')]),
      );
      sw.stop();
      expect(hit.url, 'http://x/fast');
      expect(sw.elapsedMilliseconds, lessThan(500));
      expect(attempted, contains('fast'));
    });

    test('跨平台阶段 + 降音质阶段共用同一份候选，findCandidates 只调用一次', () async {
      var findCalls = 0;
      final resolver = SmartMusicResolver(
        attempt: ({required platform, required rid, required tier, required scriptId, required scriptName}) async =>
            SmartLinkOutcome.failed('nope'),
        findCandidates: ({required title, required artist, required homeRid, required seconds, required platforms, required isCancelled}) async {
          findCalls++;
          return <SmartCandidate>[
            SmartCandidate(platform: MusicPlatform.netease, rid: 'wy:1', title: 'Song', artist: 'Artist'),
          ];
        },
      );
      final cfg = _cfg(
        order: <FallbackStrategy>[FallbackStrategy.crossPlatform, FallbackStrategy.downgradeQuality],
        crossPlatform: true,
        qualityMode: QualityFallbackMode.stepDown,
      );
      await expectLater(
        resolver.resolve(_req('qq:reuse', cfg, <LxScriptRef>[_sA])),
        throwsA(isA<SourceException>()),
      );
      expect(findCalls, 1);
    });
  });

  // 4 ── CrossSourceResolver ─────────────────────────────────────────────────
  group('CrossSourceResolver 搜索缓存与早收尾', () {
    CrossSourceRequest req() => CrossSourceRequest(
          title: 'Song',
          artist: 'Artist',
          homeRid: 'qq:1',
          wanted: MusicQuality.master,
        );

    test('同艺术家命中后 grace 窗口收口，不被慢平台拖住；二次调用走缓存', () async {
      final searched = <MusicPlatform>[];
      final resolver = CrossSourceResolver(
        router: SourceRouter(),
        search: (platform, keyword) async {
          searched.add(platform);
          if (platform == MusicPlatform.kugou) {
            await Future<void>.delayed(const Duration(milliseconds: 15));
            return <MusicSong>[
              MusicSong(id: 1, name: 'Song', artist: 'Artist', source: MusicPlatform.kugou, rid: 'kg:1'),
            ];
          }
          await Future<void>.delayed(const Duration(milliseconds: 2000));
          return const <MusicSong>[];
        },
        earlyReadyGrace: const Duration(milliseconds: 80),
        searchTimeout: const Duration(seconds: 5),
      );

      final sw = Stopwatch()..start();
      final candidates = await resolver.findCandidates(
        req(),
        platforms: <MusicPlatform>[MusicPlatform.kugou, MusicPlatform.netease],
      );
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(400));
      expect(candidates.any((c) => c.platform == MusicPlatform.kugou), isTrue);
      final before = searched.length;
      await resolver.findCandidates(
        req(),
        platforms: <MusicPlatform>[MusicPlatform.kugou, MusicPlatform.netease],
      );
      expect(searched.length, before);
    });
  });

  // 5 ── LxSourceHub ─────────────────────────────────────────────────────────
  group('LxSourceHub 自适应排序与冷却救援', () {
    test('ensureAnyAvailable：有健康脚本时保留坏脚本冷却；全部冷却才清空', () async {
      var bad = false;
      final hub = LxSourceHub(
        scripts: <LxScript>[
          const LxScript(id: 'a', name: 'A', raw: '// a'),
          const LxScript(id: 'b', name: 'B', raw: '// b'),
        ],
        engineFactory: (onMessage) {
          final e = bad ? FakeEngine(mode: 'badInit') : FakeEngine();
          e.onMessage = onMessage;
          return e;
        },
      );
      final a = hub.scripts.first;
      final b = hub.scripts.last;
      // a 先冷却，再恢复能力表（probe 不清冷却）。
      bad = true;
      await hub.probe(a);
      bad = false;
      await hub.probe(a);
      await hub.probe(b);

      // b 可用 → 不救援，a 仍在冷却 → 排序 b 在前。
      expect(hub.ensureAnyAvailable('wy'), isFalse);
      expect(
        hub.rankForSource('wy', <LxScript>[a, b], (s) => s.id).map((s) => s.id),
        <String>['b', 'a'],
      );

      // 把 b 也变成「有冷却 + 有能力表」。
      final b2 = b.copyWith(raw: '// b-v2');
      hub.setScripts(<LxScript>[a, b2]);
      bad = true;
      await hub.probe(b2);
      bad = false;
      await hub.probe(b2);

      // 两条全冷却 → 清空冷却，返回 true；再次调用变成「有可用」→ false。
      expect(hub.ensureAnyAvailable('wy'), isTrue);
      expect(hub.ensureAnyAvailable('wy'), isFalse);
      hub.dispose();
    });

    test('rankForSource：失败脚本排到未失败脚本之后', () async {
      final failing = const LxScript(id: 'fail', name: 'Fail', raw: '// fail');
      final hub = LxSourceHub(
        scripts: <LxScript>[failing],
        engineFactory: (onMessage) {
          final e = FakeEngine(failOn: <String>{'master', 'flac', '320k', '128k'});
          e.onMessage = onMessage;
          return e;
        },
      );
      await expectLater(
        hub.musicUrl(lxSource: 'wy', rid: 'wy:12345'),
        throwsA(isA<SourceException>()),
      );
      final fresh = const LxScript(id: 'fresh', name: 'Fresh', raw: '// fresh');
      hub.setScripts(<LxScript>[failing, fresh]);
      expect(
        hub.rankForSource('wy', <LxScript>[failing, fresh], (s) => s.id).map((s) => s.id),
        <String>['fresh', 'fail'],
      );
      hub.dispose();
    });
  });

  // 6 ── Preloader ───────────────────────────────────────────────────────────
  group('Preloader.runTargets 并发预解析复用', () {
    setUp(() async {
      AudioCache.useDirectory(
        Directory('${Directory.systemTemp.path}/gt_audio_failover_speed'),
      );
      await AudioCache.clear();
    });
    tearDown(() async => AudioCache.clear());

    const spec = SourceSpec(
      id: 'fake',
      platform: 'test',
      name: 'test',
      desc: '',
      seed: 0,
      fetch: _noopFetch,
    );

    test('前两个目标并发预解析，下载阶段不重复 resolveTarget', () async {
      final resolved = <String>[];
      final fetched = <String>[];
      final pre = Preloader(
        resolveTarget: (bookId, ep, isCancelled) async {
          resolved.add(ep.rid);
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return Resolved('http://x/${ep.rid}', spec, 1);
        },
        fetch: (uri, headers, part, cancelled) async {
          fetched.add(uri.toString());
          await part.writeAsBytes(List<int>.filled(64 << 10, 7));
          return 64 << 10;
        },
      );
      await pre.runTargets(<PreloadTarget>[
        PreloadTarget('b1', Episode(index: 1, rid: 'r1', name: '', duration: 60)),
        PreloadTarget('b2', Episode(index: 1, rid: 'r2', name: '', duration: 60)),
        PreloadTarget('b3', Episode(index: 1, rid: 'r3', name: '', duration: 60)),
      ]);
      // r1/r2 在预热阶段并发解析；r3 在下载阶段解析一次，无重复。
      expect(resolved.where((r) => r == 'r1').length, 1);
      expect(resolved.where((r) => r == 'r2').length, 1);
      expect(resolved.where((r) => r == 'r3').length, 1);
      expect(resolved.length, 3);
      expect(fetched.length, 3);
    });
  });
}

Future<String> _noopFetch(String rid) async => 'http://x/$rid';
