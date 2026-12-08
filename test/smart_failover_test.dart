import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// 测试只用到 just_audio 的平台接口（经 just_audio 传递依赖）。
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/cross_source.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/smart_failover.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';

import 'support/fake_just_audio.dart';

/// 智能换源：配置、策略编排、跨平台双轮匹配、取消、自动下一首。
///
/// 全部离线：解析/探测是注入的假实现，跨平台搜索也是假表。真实网络与脚本
/// 由各平台专项测试负责。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('配置模型', () {
    test('默认值与摘要', () {
      const cfg = SmartFailoverConfig.defaults;
      expect(cfg.enabled, isTrue);
      expect(cfg.qualityMode, QualityFallbackMode.stepDown);
      expect(cfg.strategyOrder, SmartFailoverConfig.defaultStrategyOrder);
      expect(cfg.platformOrder, SmartFailoverConfig.defaultPlatformOrder);
      expect(cfg.activeStrategies.length, 3);
      expect(cfg.summary(), contains('逐级到 128K'));
    });

    test('策略执行顺序可重排，编解码保持用户顺序', () {
      var cfg = SmartFailoverConfig.defaults
          .moveStrategy(FallbackStrategy.downgradeQuality, -1)
          .moveStrategy(FallbackStrategy.downgradeQuality, -1);
      expect(cfg.strategyOrder, <FallbackStrategy>[
        FallbackStrategy.downgradeQuality,
        FallbackStrategy.crossPlatform,
        FallbackStrategy.crossScript,
      ]);
      // 边界不动。
      cfg = cfg.moveStrategy(FallbackStrategy.downgradeQuality, -1);
      expect(cfg.strategyOrder.first, FallbackStrategy.downgradeQuality);

      final back = SmartFailoverConfig.decode(cfg.encode());
      expect(back.strategyOrder, cfg.strategyOrder);
      expect(back.platformOrder, cfg.platformOrder);
    });

    test('平台顺序可重排，缺项/坏值会被补全', () {
      final cfg = SmartFailoverConfig.defaults
          .movePlatform(MusicPlatform.migu, -1)
          .movePlatform(MusicPlatform.migu, -1);
      expect(cfg.platformOrder.indexOf(MusicPlatform.migu), 2);
      final back = SmartFailoverConfig.decode(cfg.encode());
      expect(back.platformOrder, cfg.platformOrder);

      final bad = SmartFailoverConfig.decode(
        '{"platformOrder":["qq","nope","qq"],"strategyOrder":["crossScript"]}',
      );
      expect(bad.platformOrder.first, MusicPlatform.qq);
      expect(bad.platformOrder.length, MusicPlatform.values.length);
      expect(bad.strategyOrder.first, FallbackStrategy.crossScript);
      expect(bad.strategyOrder.length, 3);
    });

    test('降级到 128K 与逐级降音质互斥，两个都关就是 off', () {
      var cfg = SmartFailoverConfig.defaults;
      cfg = cfg.withTo128k(true);
      expect(cfg.qualityMode, QualityFallbackMode.to128k);
      cfg = cfg.withStepDown(true);
      expect(cfg.qualityMode, QualityFallbackMode.stepDown);
      cfg = cfg.withStepDown(false);
      expect(cfg.qualityMode, QualityFallbackMode.off);
      expect(cfg.downgradeEnabled, isFalse);
      cfg = cfg.withTo128k(true);
      cfg = cfg.withTo128k(false);
      expect(cfg.qualityMode, QualityFallbackMode.off);
    });

    test('平台指定脚本：停用只影响启用态，绑定保留，重新启用后恢复', () {
      var cfg = SmartFailoverConfig.defaults.withPlatformScript(
        MusicPlatform.qq,
        'script-b',
      );
      var scripts = <LxScriptRef>[
        const LxScriptRef(id: 'script-a', name: '主音源'),
        const LxScriptRef(id: 'script-b', name: '备用音源'),
      ];
      expect(cfg.primaryScriptFor(MusicPlatform.qq, scripts)?.id, 'script-b');
      expect(cfg.bindingUsesScript('script-b'), isTrue);

      // 停用 b：绑定还在，但首选退回激活音源（第一条已启用的 a）。
      scripts = <LxScriptRef>[
        scripts[0],
        const LxScriptRef(id: 'script-b', name: '备用音源', enabled: false),
      ];
      expect(cfg.primaryScriptFor(MusicPlatform.qq, scripts)?.id, 'script-a');
      expect(cfg.bindingUsesScript('script-b'), isTrue);
      expect(cfg.boundScriptFor(MusicPlatform.qq, scripts)?.enabled, isFalse);

      // 落盘一轮再读回来，绑定不能丢。
      cfg = SmartFailoverConfig.decode(cfg.encode());
      expect(cfg.platformScriptBindings[MusicPlatform.qq], 'script-b');

      // 重新启用：指定自动恢复生效。
      scripts = <LxScriptRef>[
        scripts[0],
        const LxScriptRef(id: 'script-b', name: '备用音源'),
      ];
      expect(cfg.primaryScriptFor(MusicPlatform.qq, scripts)?.id, 'script-b');
    });

    test('坏 JSON / 空串回默认值，不把整份配置读空', () {
      expect(
        SmartFailoverConfig.decode('not json').enabled,
        SmartFailoverConfig.defaults.enabled,
      );
      expect(
        SmartFailoverConfig.decode('').qualityMode,
        SmartFailoverConfig.defaults.qualityMode,
      );
      expect(SmartFailoverConfig.isValidEncoding('{"enabled":true}'), isTrue);
      expect(SmartFailoverConfig.isValidEncoding('[]'), isFalse);
      expect(SmartFailoverConfig.isValidEncoding(null), isFalse);
    });
  });

  group('策略编排', () {
    test('fork() 并发解析互不踩状态，lastErrors 各自独立', () async {
      // 同一个 attempt（记账用）的两条不同结果：a 失败、b 命中。
      final backend = _Backend();
      backend.fail(MusicPlatform.netease, 'a', MusicQuality.flac);
      backend.ok(MusicPlatform.netease, 'b', MusicQuality.flac);

      final cfg = SmartFailoverConfig.defaults.copyWith(
        crossPlatform: false,
        crossScript: true,
        strategyOrder: const <FallbackStrategy>[FallbackStrategy.crossScript],
      );
      final shared = SmartMusicResolver(
        attempt: backend.attempt,
        findCandidates: _Candidates().find,
      );
      final forked = shared.fork();
      expect(forked, isNot(same(shared)));

      // 主实例只有 a（全失败）；fork 实例有 a+b（b 命中）。并发跑。
      final mainReq = _request(
        scripts: const <LxScriptRef>[LxScriptRef(id: 'a', name: '主音源')],
        config: cfg,
      );
      final forkReq = _request(
        scripts: const <LxScriptRef>[
          LxScriptRef(id: 'a', name: '主音源'),
          LxScriptRef(id: 'b', name: '备用音源'),
        ],
        config: cfg,
      );

      Object? mainError;
      SmartHit? hit;
      await Future.wait(<Future<void>>[
        shared.resolve(mainReq).then(
          (_) => null,
          onError: (Object e) {
            mainError = e;
          },
        ),
        forked.resolve(forkReq).then((v) => hit = v),
      ]);

      expect(mainError, isNotNull, reason: '主实例没有可用脚本，应当失败');
      expect(hit, isNotNull);
      final SmartHit got = hit!;
      expect(got.url, 'https://mock.cdn/wy_b_flac.mp3');
      expect(got.script.id, 'b');
      // 两条链各有自己的错误清单：fork 的命中不清空主实例的失败记录，
      // 主实例的失败也不污染 fork（命中后 fork 的错误只留 a 那一条）。
      expect(shared.lastErrors, anyElement(contains('主音源')));
      expect(forked.lastErrors, anyElement(contains('主音源')));
      expect(
        forked.lastErrors.where((e) => e.contains('备用音源')),
        isEmpty,
        reason: 'fork 命中不该留下备用脚本的失败记录',
      );
      // 再跑一轮：fork 的 _tried 是自己的，仍能命中 b（不会被主实例的状态跳过）。
      final again = await forked.resolve(forkReq);
      expect(again.url, got.url);
      expect(backend.calls.where((c) => c == 'wy|b|flac').length, 2);
    });

    test('严格按 strategyOrder：跨脚本排在跨平台前就先试备用脚本', () async {
      final backend = _Backend();
      backend.fail(MusicPlatform.netease, 'a', MusicQuality.flac);
      backend.ok(MusicPlatform.netease, 'b', MusicQuality.flac);
      final candidates = _Candidates();
      final resolver = SmartMusicResolver(
        attempt: backend.attempt,
        findCandidates: candidates.find,
      );
      final cfg = SmartFailoverConfig.defaults.copyWith(
        crossPlatform: false,
        crossScript: true,
        qualityMode: QualityFallbackMode.off,
        strategyOrder: const <FallbackStrategy>[
          FallbackStrategy.crossScript,
          FallbackStrategy.crossPlatform,
        ],
      );
      final hit = await resolver.resolve(
        _request(scripts: _twoScripts, config: cfg),
      );
      expect(hit.script.id, 'b');
      expect(hit.switchedScript, isTrue);
      expect(backend.calls, <String>['wy|a|flac', 'wy|b|flac']);
    });

    test('跨平台策略按平台顺序 + 匹配轮次走，跳过原平台', () async {
      final backend = _Backend();
      backend.fail(MusicPlatform.netease, 'a', MusicQuality.flac);
      backend.fail(MusicPlatform.netease, 'b', MusicQuality.flac);
      backend.ok(MusicPlatform.kugou, 'a', MusicQuality.flac);
      final candidates = _Candidates(<SmartCandidate>[
        // 第二轮（同名其他艺术家）的 QQ 排在列表后面，但绝不能先试。
        const SmartCandidate(
          platform: MusicPlatform.qq,
          rid: 'qq:1',
          title: '七里香',
          artist: '别人',
          sameArtist: false,
        ),
        const SmartCandidate(
          platform: MusicPlatform.kugou,
          rid: 'kg:1',
          title: '七里香',
          artist: '周杰伦',
        ),
      ]);
      final resolver = SmartMusicResolver(
        attempt: backend.attempt,
        findCandidates: candidates.find,
      );
      final cfg = SmartFailoverConfig.defaults.copyWith(
        crossScript: true,
        qualityMode: QualityFallbackMode.off,
        strategyOrder: const <FallbackStrategy>[
          FallbackStrategy.crossPlatform,
        ],
      );
      final hit = await resolver.resolve(
        _request(scripts: _twoScripts, config: cfg),
      );
      expect(hit.platform, MusicPlatform.kugou);
      expect(hit.rid, 'kg:1');
      expect(hit.switchedPlatform, isTrue);
      // 两轮都搜了四个平台（原平台除外），顺序就是设置里的平台顺序。
      expect(candidates.lastPlatforms, isNot(contains(MusicPlatform.netease)));
      expect(candidates.lastPlatforms.first, MusicPlatform.qq);
    });

    test('母带档位不符只跳过 (脚本, 档位)，不拉黑同平台，降到 320K 秒播', () async {
      final backend = _Backend();
      // 要母带回 320K：直链可播，但绝不是母带。
      backend.ok(MusicPlatform.netease, 'a', MusicQuality.master, actual: MusicQuality.k320);
      // 同平台另一条脚本：仍然会被试到（平台没被拉黑）。
      backend.fail(MusicPlatform.netease, 'b', MusicQuality.master);
      for (final tier in <MusicQuality>[
        MusicQuality.hires,
        MusicQuality.flac24bit,
        MusicQuality.flac,
      ]) {
        backend.fail(MusicPlatform.netease, 'a', tier);
        backend.fail(MusicPlatform.netease, 'b', tier);
      }
      final resolver = SmartMusicResolver(
        attempt: backend.attempt,
        findCandidates: _Candidates().find,
      );
      final cfg = SmartFailoverConfig.defaults.copyWith(
        crossPlatform: false,
        crossScript: true,
        strategyOrder: const <FallbackStrategy>[
          FallbackStrategy.crossScript,
          FallbackStrategy.downgradeQuality,
        ],
      );
      final hit = await resolver.resolve(
        _request(scripts: _twoScripts, config: cfg, wanted: MusicQuality.master),
      );
      expect(hit.actualTier, MusicQuality.k320);
      expect(hit.qualityDowngraded, isTrue);
      // 320K 用的是「母带请求时暂存的那条实测直链」，没再发一次请求。
      expect(hit.reusedCache, isTrue);
      expect(
        backend.calls.where((c) => c.endsWith('|320k')),
        isEmpty,
      );
      // 同平台脚本 b 确实被试过：单个脚本的档位不符没有连坐平台。
      expect(backend.calls, contains('wy|b|master'));
    });

    test('逐级降音质确实走到 320K 与 128K（不被 8 次预算卡死）', () async {
      for (final target in <MusicQuality>[
        MusicQuality.k320,
        MusicQuality.k128,
      ]) {
        final backend = _Backend();
        backend.fail(MusicPlatform.netease, 'a', MusicQuality.master);
        backend.ok(
          MusicPlatform.netease,
          'a',
          target,
          actual: target,
        );
        final resolver = SmartMusicResolver(
          attempt: backend.attempt,
          // 故意把总预算压回旧值 8：降音质阶段仍必须走到底。
          maxAttempts: 8,
          findCandidates: _Candidates(<SmartCandidate>[
            for (final p in <MusicPlatform>[
              MusicPlatform.qq,
              MusicPlatform.kugou,
              MusicPlatform.kuwo,
              MusicPlatform.migu,
            ])
              SmartCandidate(
                platform: p,
                rid: '${p.id}:1',
                title: '七里香',
                artist: '周杰伦',
              ),
          ]).find,
        );
        final cfg = SmartFailoverConfig.defaults.copyWith(
          crossScript: true,
          qualityMode: QualityFallbackMode.stepDown,
        );
        final hit = await resolver.resolve(
          _request(
            scripts: _twoScripts,
            config: cfg,
            wanted: MusicQuality.master,
          ),
        );
        expect(hit.actualTier, target);
        expect(backend.calls.last, 'wy|a|${target.id}');
      }
    });

    test('降级到 128K：直接只要 128K', () async {
      final backend = _Backend();
      backend.fail(MusicPlatform.netease, 'a', MusicQuality.master);
      backend.ok(MusicPlatform.netease, 'a', MusicQuality.k128);
      final resolver = SmartMusicResolver(
        attempt: backend.attempt,
        findCandidates: _Candidates().find,
      );
      final cfg = SmartFailoverConfig.defaults.copyWith(
        crossPlatform: false,
        crossScript: false,
        qualityMode: QualityFallbackMode.to128k,
      );
      final hit = await resolver.resolve(
        _request(
          scripts: _twoScripts,
          config: cfg,
          wanted: MusicQuality.master,
        ),
      );
      expect(hit.actualTier, MusicQuality.k128);
      expect(backend.calls, <String>['wy|a|master', 'wy|a|128k']);
    });

    test('总开关关闭：首选失败即止，不再尝试备用脚本', () async {
      final backend = _Backend();
      backend.fail(MusicPlatform.netease, 'a', MusicQuality.flac);
      backend.ok(MusicPlatform.netease, 'b', MusicQuality.flac);
      final resolver = SmartMusicResolver(
        attempt: backend.attempt,
        findCandidates: _Candidates().find,
      );
      final cfg = SmartFailoverConfig.defaults.copyWith(enabled: false);
      await expectLater(
        resolver.resolve(_request(scripts: _twoScripts, config: cfg)),
        throwsA(isA<SourceException>()),
      );
      expect(backend.calls, <String>['wy|a|flac']);
    });

    test('预算耗尽前已缓存低档可播直链：结束时救回该档', () async {
      final backend = _Backend();
      // 要母带，实得全景声（可播）——会被缓存。atmos 不在 master 的降级
      // ladder 里（ladderFor 排除了非用户主动选的 atmos），所以只有结尾
      // 的 rescue 能把它救回来。
      backend.ok(
        MusicPlatform.netease,
        'a',
        MusicQuality.master,
        actual: MusicQuality.atmos,
      );
      var callCount = 0;
      Future<SmartLinkOutcome> delayedAttempt({
        required MusicPlatform platform,
        required String rid,
        required MusicQuality tier,
        required String scriptId,
        required String scriptName,
      }) async {
        callCount++;
        if (callCount == 2) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        return backend.attempt(
          platform: platform,
          rid: rid,
          tier: tier,
          scriptId: scriptId,
          scriptName: scriptName,
        );
      }

      final resolver = SmartMusicResolver(
        attempt: delayedAttempt,
        findCandidates: _Candidates().find,
        budget: const Duration(milliseconds: 1),
      );
      final cfg = SmartFailoverConfig.defaults.copyWith(
        crossPlatform: false,
        crossScript: false,
        qualityMode: QualityFallbackMode.stepDown,
        strategyOrder: const <FallbackStrategy>[
          FallbackStrategy.downgradeQuality,
        ],
      );
      final hit = await resolver.resolve(
        _request(
          scripts: const <LxScriptRef>[LxScriptRef(id: 'a', name: '主音源')],
          config: cfg,
          wanted: MusicQuality.master,
        ),
      );
      expect(hit.actualTier, MusicQuality.atmos);
      expect(hit.qualityDowngraded, isTrue);
      expect(hit.reusedCache, isTrue);
      expect(hit.url, 'https://mock.cdn/wy_a_master.mp3');
    });

    test('QualityFallbackMode.off：即使有缓存低档可播也绝不救回', () async {
      final backend = _Backend();
      backend.ok(
        MusicPlatform.netease,
        'a',
        MusicQuality.master,
        actual: MusicQuality.atmos,
      );
      var callCount = 0;
      Future<SmartLinkOutcome> delayedAttempt({
        required MusicPlatform platform,
        required String rid,
        required MusicQuality tier,
        required String scriptId,
        required String scriptName,
      }) async {
        callCount++;
        if (callCount == 2) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        return backend.attempt(
          platform: platform,
          rid: rid,
          tier: tier,
          scriptId: scriptId,
          scriptName: scriptName,
        );
      }

      final resolver = SmartMusicResolver(
        attempt: delayedAttempt,
        findCandidates: _Candidates().find,
        budget: const Duration(milliseconds: 1),
      );
      final cfg = SmartFailoverConfig.defaults.copyWith(
        crossPlatform: false,
        crossScript: false,
        qualityMode: QualityFallbackMode.off,
        strategyOrder: const <FallbackStrategy>[
          FallbackStrategy.downgradeQuality,
        ],
      );
      await expectLater(
        resolver.resolve(
          _request(
            scripts: const <LxScriptRef>[LxScriptRef(id: 'a', name: '主音源')],
            config: cfg,
            wanted: MusicQuality.master,
          ),
        ),
        throwsA(isA<SourceException>()),
      );
    });

    test('isCancelled：用户切歌后立刻中止，不继续下一条脚本', () async {
      final backend = _Backend();
      var cancelled = false;
      backend.onCall = () => cancelled = true;
      backend.fail(MusicPlatform.netease, 'a', MusicQuality.flac);
      backend.ok(MusicPlatform.netease, 'b', MusicQuality.flac);
      final resolver = SmartMusicResolver(
        attempt: backend.attempt,
        findCandidates: _Candidates().find,
      );
      await expectLater(
        resolver.resolve(
          _request(
            scripts: _twoScripts,
            config: SmartFailoverConfig.defaults,
            isCancelled: () => cancelled,
          ),
        ),
        throwsA(isA<SmartFailoverCancelled>()),
      );
      expect(backend.calls, <String>['wy|a|flac']);
    });

    test('三类轻提示：开关与文案', () {
      const hit = SmartHit(
        url: 'https://x/320.mp3',
        platform: MusicPlatform.qq,
        rid: 'qq:1',
        requestedTier: MusicQuality.master,
        actualTier: MusicQuality.k320,
        script: LxScriptRef(id: 'a', name: 'ikun'),
        originPlatform: MusicPlatform.netease,
        originScriptId: 'a',
        qualityDowngraded: true,
        switchedPlatform: true,
        switchedScript: false,
      );
      final on = hit.notifications(SmartFailoverConfig.defaults);
      expect(on, contains('音质已降级为 极高 320K'));
      expect(on, contains('已切换至 QQ音乐 · ikun 播放'));

      final off = hit.notifications(
        SmartFailoverConfig.defaults.copyWith(
          notifyQualityDowngrade: false,
          notifyCrossScript: false,
        ),
      );
      expect(off, isEmpty);

      // 同平台换脚本：文案不带平台名。
      const scriptOnly = SmartHit(
        url: 'https://x/a.mp3',
        platform: MusicPlatform.netease,
        rid: 'wy:1',
        requestedTier: MusicQuality.flac,
        actualTier: MusicQuality.flac,
        script: LxScriptRef(id: 'b', name: '备用'),
        originPlatform: MusicPlatform.netease,
        originScriptId: 'a',
        qualityDowngraded: false,
        switchedPlatform: false,
        switchedScript: true,
      );
      expect(
        scriptOnly.notifications(SmartFailoverConfig.defaults),
        <String>['已切换至 备用 播放'],
      );
    });
  });

  group('跨平台候选：两轮匹配 + 跳过原平台', () {
    test('先同名同艺术家，再同名其他艺术家；原平台不搜', () async {
      final searched = <MusicPlatform>[];
      final resolver = CrossSourceResolver(
        router: SourceRouter(customSpecs: const <SourceSpec>[]),
        search: (platform, keyword) async {
          searched.add(platform);
          return <MusicSong>[
            if (platform == MusicPlatform.qq)
              _song(platform, '七里香', artist: '别人', rid: 'qq:other'),
            if (platform == MusicPlatform.kugou)
              _song(platform, '七里香', artist: '周杰伦', rid: 'kg:right'),
            if (platform == MusicPlatform.netease)
              _song(platform, '七里香', artist: '周杰伦', rid: 'wy:1'),
            if (platform == MusicPlatform.kuwo)
              _song(platform, '七里香', artist: '周杰伦', rid: 'kw:1'),
          ];
        },
      );
      const request = CrossSourceRequest(
        title: '七里香',
        artist: '周杰伦 / 杨瑞代',
        homeRid: 'wy:1',
        wanted: MusicQuality.flac,
        seconds: 299,
      );
      final got = await resolver.findCandidates(
        request,
        platforms: const <MusicPlatform>[
          MusicPlatform.qq,
          MusicPlatform.netease,
          MusicPlatform.kugou,
          MusicPlatform.kuwo,
          MusicPlatform.migu,
        ],
      );
      expect(searched, isNot(contains(MusicPlatform.netease)));
      expect(got.map((c) => c.rid).toList(), <String>['kg:right', 'kw:1', 'qq:other']);
      expect(got[0].sameArtist, isTrue);
      expect(got[1].sameArtist, isTrue);
      expect(got[2].sameArtist, isFalse);
    });

    test('单平台超时不影响其他平台', () async {
      final resolver = CrossSourceResolver(
        router: SourceRouter(customSpecs: const <SourceSpec>[]),
        // 真实参数名是 searchTimeout（单平台搜索超时），见 lib/cross_source.dart。
        searchTimeout: const Duration(milliseconds: 20),
        search: (platform, keyword) async {
          if (platform == MusicPlatform.qq) {
            await Future<void>.delayed(const Duration(milliseconds: 200));
            return const <MusicSong>[];
          }
          return <MusicSong>[
            _song(platform, '七里香', rid: '${platform.id}:1'),
          ];
        },
      );
      const request = CrossSourceRequest(
        title: '七里香',
        artist: '周杰伦',
        homeRid: 'wy:1',
        wanted: MusicQuality.flac,
      );
      final errors = <String>[];
      final got = await resolver.findCandidates(
        request,
        platforms: const <MusicPlatform>[
          MusicPlatform.qq,
          MusicPlatform.kugou,
        ],
        errors: errors,
      );
      expect(got.map((c) => c.platform), <MusicPlatform>[MusicPlatform.kugou]);
      expect(errors.join(), contains('搜索超时'));
    });

    test('取消后不再搜索', () async {
      var searched = 0;
      final resolver = CrossSourceResolver(
        router: SourceRouter(customSpecs: const <SourceSpec>[]),
        search: (platform, keyword) async {
          searched++;
          return const <MusicSong>[];
        },
      );
      const request = CrossSourceRequest(
        title: '七里香',
        artist: '周杰伦',
        homeRid: 'wy:1',
        wanted: MusicQuality.flac,
      );
      final got = await resolver.findCandidates(
        request,
        isCancelled: () => true,
      );
      expect(got, isEmpty);
      expect(searched, 0);
    });
  });

  group('播放器：失败自动下一首 / 失败态手动切歌', () {
    late FakeJustAudioPlatform fakePlatform;
    late Directory cacheDirectory;
    const audioSessionChannel = MethodChannel('com.ryanheise.audio_session');

    setUp(() async {
      cacheDirectory = await Directory.systemTemp.createTemp(
        'gt-smart-failover-',
      );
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

    AppState stateWith({
      required int total,
      SmartFailoverConfig? smart,
    }) {
      final state = AppState();
      state.db['b1'] = BookAudio(
        id: 'b1',
        title: '测试专辑',
        artist: '测试歌手',
        albumId: 1,
        cover: '',
        palette: CoverPalette.fallback,
        total: total,
        episodes: <Episode>[
          for (var i = 1; i <= total; i++)
            Episode(index: i, rid: 'rid_$i', name: '第$i回', duration: 1200),
        ],
      );
      state.bookId = 'b1';
      state.epIndex = 1;
      state.crossFade = false;
      state.smartFailover = smart ?? SmartFailoverConfig.defaults;
      return state;
    }

    /// 坏链路由器：`resolve` 成功、加载失败（正是「解析出来了但播不动」那类）。
    ///
    /// SourceRouter 没有 debug 计数钩子，取链次数就让自定义 `fetch` 自己数。
    SourceRouter failingRouter({List<int>? fetchCalls}) {
      return SourceRouter(
        customSpecs: <SourceSpec>[
          SourceSpec(
            id: 'src_bad',
            platform: '测试源',
            name: '坏链',
            desc: 'desc',
            seed: 100,
            fetch: (rid) async {
              fetchCalls?.add(1);
              return 'https://mock.cdn/bad_cdn.mp3';
            },
          ),
        ],
      );
    }

    test('失败自动下一首，连续失败到上限停手，且绝不重试同一首', () async {
      fakePlatform.failUrls.add('https://mock.cdn/bad_cdn.mp3');
      final state = stateWith(total: 4);
      final toasts = <String>[];
      final router = failingRouter();
      final service = PlayerService(
        state,
        sources: router,
        audioCache: false,
        onToast: (m) => toasts.add(m),
      );
      await service.init();

      await service.load(autoplay: true);
      expect(service.consecutiveFailures, 1);
      // 350ms 后自动切到下一首。
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(state.epIndex, 2);
      expect(toasts, contains('播放失败，已自动切换下一首'));

      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(state.epIndex, 3);
      expect(service.consecutiveFailures, 3);
      expect(service.failCapReached, isTrue);

      // 到上限后不再盲跳：停在第 3 回。
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(state.epIndex, 3);

      await service.dispose();
    });

    test('单曲队列失败不会死循环重试同一首', () async {
      fakePlatform.failUrls.add('https://mock.cdn/bad_cdn.mp3');
      final state = stateWith(total: 1);
      final toasts = <String>[];
      final fetchCalls = <int>[];
      final router = failingRouter(fetchCalls: fetchCalls);
      final service = PlayerService(
        state,
        sources: router,
        audioCache: false,
        onToast: (m) => toasts.add(m),
      );
      await service.init();

      await service.load(autoplay: true);
      expect(service.consecutiveFailures, 1);
      final callsAfterFirst = fetchCalls.length;
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(service.consecutiveFailures, 1);
      expect(fetchCalls.length, callsAfterFirst);
      expect(toasts, isEmpty);

      await service.dispose();
    });

    test('自动下一首通知可以关掉，但照样切歌', () async {
      fakePlatform.failUrls.add('https://mock.cdn/bad_cdn.mp3');
      final state = stateWith(
        total: 3,
        smart: SmartFailoverConfig.defaults.copyWith(notifyAutoNext: false),
      );
      final toasts = <String>[];
      final service = PlayerService(
        state,
        sources: failingRouter(),
        audioCache: false,
        onToast: (m) => toasts.add(m),
      );
      await service.init();
      await service.load(autoplay: true);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(state.epIndex, 2);
      expect(toasts, isEmpty);
      await service.dispose();
    });

    test('失败态下手动下一首立即换歌，不再原地重试', () async {
      fakePlatform.failUrls.add('https://mock.cdn/bad_cdn.mp3');
      final state = stateWith(
        total: 3,
        smart: SmartFailoverConfig.defaults.copyWith(autoNextOnError: false),
      );
      final service = PlayerService(
        state,
        sources: failingRouter(),
        audioCache: false,
      );
      await service.init();
      await service.load(autoplay: true);
      expect(service.lastError, isNotNull);
      expect(state.epIndex, 1);

      await service.next();
      expect(state.epIndex, 2);
      await service.dispose();
    });
  });
}

// ── 测试替身 ────────────────────────────────────────────────────────────────

class _Backend {
  final List<String> calls = <String>[];
  final Map<String, SmartLinkOutcome> _replies = <String, SmartLinkOutcome>{};
  void Function()? onCall;

  String _key(MusicPlatform p, String script, MusicQuality tier) =>
      '${p.id}|$script|${tier.id}';

  void fail(MusicPlatform p, String script, MusicQuality tier) {
    _replies[_key(p, script, tier)] = const SmartLinkOutcome.failed('没有直链');
  }

  void ok(
    MusicPlatform p,
    String script,
    MusicQuality tier, {
    MusicQuality? actual,
  }) {
    _replies[_key(p, script, tier)] = SmartLinkOutcome(
      url: 'https://mock.cdn/${p.id}_${script}_${tier.id}.mp3',
      actual: actual ?? tier,
    );
  }

  Future<SmartLinkOutcome> attempt({
    required MusicPlatform platform,
    required String rid,
    required MusicQuality tier,
    required String scriptId,
    required String scriptName,
  }) async {
    calls.add('${platform.id}|$scriptId|${tier.id}');
    onCall?.call();
    return _replies[_key(platform, scriptId, tier)] ??
        const SmartLinkOutcome.failed('没有直链');
  }
}

class _Candidates {
  _Candidates([this._list = const <SmartCandidate>[]]);

  final List<SmartCandidate> _list;
  List<MusicPlatform> lastPlatforms = const <MusicPlatform>[];

  Future<List<SmartCandidate>> find({
    required String title,
    required String artist,
    required String homeRid,
    required int seconds,
    required List<MusicPlatform> platforms,
    required bool Function() isCancelled,
  }) async {
    lastPlatforms = List<MusicPlatform>.of(platforms);
    if (isCancelled()) return const <SmartCandidate>[];
    return _list;
  }
}

const List<LxScriptRef> _twoScripts = <LxScriptRef>[
  LxScriptRef(id: 'a', name: '主音源'),
  LxScriptRef(id: 'b', name: '备用音源'),
];

SmartFailoverRequest _request({
  required List<LxScriptRef> scripts,
  required SmartFailoverConfig config,
  MusicQuality wanted = MusicQuality.flac,
  bool Function()? isCancelled,
}) => SmartFailoverRequest(
  title: '七里香',
  artist: '周杰伦',
  rid: 'wy:186016',
  wanted: wanted,
  seconds: 299,
  config: config,
  scripts: scripts,
  isCancelled: isCancelled,
);

MusicSong _song(
  MusicPlatform platform,
  String name, {
  String artist = '周杰伦',
  String? rid,
  int seconds = 299,
}) => MusicSong(
  id: 1,
  name: name,
  artist: artist,
  seconds: seconds,
  source: platform,
  rid: rid ?? '${platform.id}:1',
);
