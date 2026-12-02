// 音源调度的行为契约（不是性能数字，是「不许悄悄变坏」的那几条）：
//   1. 母带链路跳过字节探测，其余链路照探；
//   2. 预取失败不结算权重 —— 否则可用性会被 App 自己的小动作单边拉低；
//   3. 解析成功即落缓存，第二次不再发请求。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/source.dart';
import 'package:shared_preferences/shared_preferences.dart';

SourceSpec spec(
  String id, {
  required Future<String> Function(String rid) fetch,
  bool trustedMaster = false,
  int seed = 10,
  Duration? lifetime,
}) => SourceSpec(
  id: id,
  platform: 'p',
  name: id,
  desc: 'd',
  seed: seed,
  fetch: fetch,
  trustedMaster: trustedMaster,
  lifetime: lifetime,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('母带链路跳过字节探测，普通链路仍探测', () async {
    final probed = <String>[];
    Future<int?> probe(String url) async {
      probed.add(url);
      return 24 * 1024 * 1024;
    }

    final master = SourceRouter(
      customSpecs: [
        spec(
          'm',
          trustedMaster: true,
          fetch: (rid) async => 'https://cdn/$rid.mp3',
        ),
      ],
      byteProbe: probe,
    );
    await master.resolve('rid_1', forceRefresh: true);
    expect(probed, isEmpty, reason: '母带链路不该为一次探测付 300ms');

    final plain = SourceRouter(
      customSpecs: [spec('n', fetch: (rid) async => 'https://cdn/$rid.mp3')],
      byteProbe: probe,
    );
    await plain.resolve('rid_1', forceRefresh: true);
    expect(probed, hasLength(1), reason: '酷我那种源必须探，否则会放出试听残片');
  });

  test(
    'short music passes both resolution and health checks by content identity',
    () async {
      final source = spec(
        'short',
        fetch: (rid) async => 'https://cdn/$rid.mp3',
      );
      final router = SourceRouter(
        customSpecs: [source],
        byteProbe: (_) async => 1440000,
      );
      addTearDown(router.dispose);
      expect((await router.resolve('wy:1')).url, contains('wy:1'));
      expect((await router.probeSource(source, 'wy:1')).ok, isTrue);
      expect((await router.probeSource(source, 'rid_1')).ok, isFalse);
      await expectLater(
        router.resolve('rid_1'),
        throwsA(isA<SourceException>()),
      );
    },
  );

  test('health probe uses catalogue duration rather than a fixed music byte minimum', () async {
    final source = spec('probe', fetch: (rid) async => 'https://cdn/$rid.mp3');
    final router = SourceRouter(
      customSpecs: [source],
      mediaProbe: (_, _) async =>
          const MediaProbe(bytes: 1440000, format: 'mp3', bitrate: 128),
    );
    addTearDown(router.dispose);
    expect(
      (await router.probeSource(source, 'wy:1', expectedSeconds: 90)).ok,
      isTrue,
    );
    expect(
      (await router.probeSource(source, 'wy:1', expectedSeconds: 269)).ok,
      isFalse,
    );
  });

  test('预取失败不结算权重，用户点播失败才记失败', () async {
    final router = SourceRouter(
      customSpecs: [spec('bad', fetch: (rid) async => throw Exception('挂了'))],
      byteProbe: (url) async => 24 * 1024 * 1024,
    );
    await router.init();

    router.prefetch('rid_1');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(router.stat('bad').fail, 0, reason: '预取是 App 自己的小动作，不该给链路扣分');

    await expectLater(
      router.resolve('rid_1', forceRefresh: true),
      throwsA(isA<SourceException>()),
    );
    expect(router.stat('bad').fail, 1, reason: '用户真的等了这一次，才记失败');
    router.dispose();
  });

  test('解析成功即落缓存，同一 rid 第二次不再发请求', () async {
    var calls = 0;
    final router = SourceRouter(
      customSpecs: [
        spec(
          's',
          trustedMaster: true,
          fetch: (rid) async {
            calls++;
            return 'https://cdn/$rid.mp3';
          },
        ),
      ],
      byteProbe: (url) async => 24 * 1024 * 1024,
    );
    final first = await router.resolve('rid_1', forceRefresh: true);
    final second = await router.resolve('rid_1');
    expect(calls, 1);
    expect(second.url, first.url);
    expect(router.hasCached('rid_1'), isTrue);
    router.dispose();
  });

  test('风控失败进冷却：这一轮不再碰它，也不记进权重分母', () async {
    var badCalls = 0;
    var goodCalls = 0;
    final router = SourceRouter(
      customSpecs: [
        spec(
          'bad',
          seed: 90, // 排在最前，第一轮一定先试它
          fetch: (rid) async {
            badCalls += 1;
            throw const SourceException(
              'HTTP 429',
              kind: SourceErrorKind.riskControl,
              retryAfter: Duration(hours: 2),
            );
          },
        ),
        spec(
          'good',
          fetch: (rid) async {
            goodCalls += 1;
            return 'https://cdn/$rid.mp3';
          },
        ),
      ],
      byteProbe: (url) async => 24 * 1024 * 1024,
    );
    await router.init();

    await router.resolve('r1', forceRefresh: true);
    expect(badCalls, 1);
    final st = router.stat('bad');
    expect(st.cooling, isTrue);
    expect(st.fail, 0, reason: '被限流不是链路坏了，权重分母不该动');
    expect(st.cooldownReason, contains('429'));

    // 源站说要等两小时，但冷却最多 15 分钟：雪藏半天等于删掉这条链路。
    final left = router.cooldownLeft('bad')!;
    expect(left.inMinutes, lessThanOrEqualTo(15));

    await router.resolve('r2', forceRefresh: true);
    expect(badCalls, 1, reason: '冷却中的链路不该被再次请求');
    expect(goodCalls, 2, reason: '这一轮该由下一条链路接手');
    router.dispose();
  });

  test('全都在冷却也再试一次：用户按了播放，不能空手回去', () async {
    var calls = 0;
    final router = SourceRouter(
      customSpecs: [
        spec(
          'only',
          fetch: (rid) async {
            calls += 1;
            if (calls == 1) {
              throw const SourceException(
                'HTTP 429',
                kind: SourceErrorKind.riskControl,
              );
            }
            return 'https://cdn/$rid.mp3';
          },
        ),
      ],
      byteProbe: (url) async => 24 * 1024 * 1024,
    );
    await router.init();

    await expectLater(router.resolve('r1'), throwsA(isA<SourceException>()));
    expect(router.stat('only').cooling, isTrue);

    // 唯一链路还在冷却里，这一轮仍要撞一次：报「都在冷却」等于让用户点不动。
    final res = await router.resolve('r2', forceRefresh: true);
    expect(res.url, 'https://cdn/r2.mp3');
    expect(calls, 2);
    // 撞成功了就把冷却摘掉，否则接下来十几分钟每次点播放都要多花一次请求。
    expect(router.stat('only').cooling, isFalse);
    router.dispose();
  });

  test('网络抖动只冷 20 秒：短到值得再试', () async {
    final router = SourceRouter(
      customSpecs: [
        spec(
          'flaky',
          fetch: (rid) async {
            throw const SocketException('down');
          },
        ),
      ],
      byteProbe: (url) async => 24 * 1024 * 1024,
    );
    await router.init();
    await expectLater(
      router.resolve('r1', forceRefresh: true),
      throwsA(isA<SourceException>()),
    );
    final st = router.stat('flaky');
    expect(st.cooling, isTrue);
    expect(st.fail, 0, reason: '网络失败不进分母');
    expect(
      st.cooldownLeft!.inSeconds,
      lessThanOrEqualTo(SourceRouter.networkCooldown.inSeconds),
    );
    expect(
      st.cooldownLeft!.inSeconds,
      greaterThan(SourceRouter.networkCooldown.inSeconds - 5),
    );
    router.dispose();
  });

  test('直链寿命显式化：留 30 秒余量，快过期就当缓存无效', () async {
    var shortCalls = 0;
    final shortLived = SourceRouter(
      customSpecs: [
        spec(
          'short',
          trustedMaster: true,
          // 寿命 10 秒 < 余量 30 秒 → 落缓存的同时就该算「已过期」。
          lifetime: const Duration(seconds: 10),
          fetch: (rid) async {
            shortCalls += 1;
            return 'https://cdn/$rid.mp3';
          },
        ),
      ],
    );
    final first = await shortLived.resolve('r1');
    expect(first.expiresAt, isNotNull);
    expect(first.expired, isTrue, reason: '剩不到余量的地址不该被当成可播');
    await shortLived.resolve('r1');
    expect(shortCalls, 2, reason: '余量内的直链必须重新解析，否则播放器一拉就 403');
    expect(shortLived.cachedExpiry('r1'), isNotNull);

    var longCalls = 0;
    final longLived = SourceRouter(
      customSpecs: [
        spec(
          'long',
          trustedMaster: true,
          lifetime: const Duration(minutes: 10),
          fetch: (rid) async {
            longCalls += 1;
            return 'https://cdn/$rid.mp3';
          },
        ),
      ],
    );
    final hit = await longLived.resolve('r1');
    expect(hit.expired, isFalse);
    final again = await longLived.resolve('r1');
    expect(longCalls, 1, reason: '还有十分钟的地址没必要重解析');
    expect(again.expiresAt, hit.expiresAt);
  });

  test('冷却只在「被挡回来/连不上」时发生，解析失败照常进分母', () async {
    final router = SourceRouter(
      customSpecs: [
        spec(
          'broken',
          fetch: (rid) async {
            throw const SourceException('取不到地址');
          },
        ),
      ],
      byteProbe: (url) async => 24 * 1024 * 1024,
    );
    await router.init();
    await expectLater(
      router.resolve('r1', forceRefresh: true),
      throwsA(isA<SourceException>()),
    );
    expect(router.stat('broken').fail, 1);
    expect(router.stat('broken').cooling, isFalse);
    expect(retryAfterOf(const SourceException('x')), isNull);
    expect(
      retryAfterOf(
        const SourceException(
          'x',
          kind: SourceErrorKind.riskControl,
          retryAfter: Duration(seconds: 30),
        ),
      ),
      const Duration(seconds: 30),
    );
  });

  test('档位一致性：母带链路给回 16bit FLAC，判不符并换下一条', () async {
    final router = SourceRouter(
      customSpecs: [
        qualitySpec('lossy-master', seed: 90),
        qualitySpec('honest', seed: 1, tag: 'ok-'),
      ],
      mediaProbe: (url, headers) async => url.contains('ok-')
          ? const MediaProbe(
              bytes: 47000000,
              format: 'flac',
              sampleRate: 96000,
              bits: 24,
              channels: 2,
            )
          : const MediaProbe(
              bytes: 21000000,
              format: 'flac',
              sampleRate: 44100,
              bits: 16,
              channels: 2,
            ),
    );
    final hit = await router.resolve(
      'r1',
      forceRefresh: true,
      quality: MusicQuality.master,
    );
    expect(hit.source.id, 'honest', reason: '16bit 的不能当母带收下');
    expect(hit.quality, MusicQuality.master);
    router.dispose();
  });

  test('档位一致性：全都不达标时抛「档位不符」，不静默降档', () async {
    final router = SourceRouter(
      customSpecs: [qualitySpec('only')],
      mediaProbe: (url, headers) async => const MediaProbe(
        bytes: 21000000,
        format: 'flac',
        sampleRate: 44100,
        bits: 16,
        channels: 2,
      ),
    );
    await expectLater(
      router.resolve('r1', forceRefresh: true, quality: MusicQuality.master),
      throwsA(
        predicate((Object e) => e is SourceException && '$e'.contains('档位不符')),
      ),
    );
    router.dispose();
  });

  test('档位一致性：请求 128K 时 16bit FLAC 也放行（只拦虚高的档）', () async {
    final router = SourceRouter(
      customSpecs: [qualitySpec('only')],
      mediaProbe: (url, headers) async => const MediaProbe(
        bytes: 21000000,
        format: 'flac',
        sampleRate: 44100,
        bits: 16,
        channels: 2,
      ),
    );
    final hit = await router.resolve(
      'r1',
      forceRefresh: true,
      quality: MusicQuality.k128,
    );
    expect(hit.url, contains('.flac'));
    router.dispose();
  });
}

/// 一条「会按档位交链」的链路：请求哪档就回哪档的地址（真实内容由 mediaProbe 判定）。
SourceSpec qualitySpec(String id, {int seed = 10, String tag = ''}) =>
    SourceSpec(
      id: id,
      platform: 'p',
      name: id,
      desc: 'd',
      seed: seed,
      trustedMaster: true,
      fetch: (rid) async => 'https://cdn/$tag$rid.flac',
      fetchQuality: (rid, q) async =>
          SourceLink('https://cdn/$tag$rid.flac', quality: q),
    );
