import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/bili.dart';
import 'package:gt_listen/lx_sandbox.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/source.dart';

import 'lx_fake_engine.dart';

LxScript scriptOf({
  String name = '测试源',
  String author = '本地',
  bool enabled = true,
}) =>
    LxScript.parse('/* @name $name\n * @author $author */\n// body')!
        .copyWith(enabled: enabled);

LxSourceHub hubOf(FakeEngine engine, {List<LxScript>? scripts}) => LxSourceHub(
  scripts: scripts ?? <LxScript>[scriptOf()],
  engineFactory: (onMessage) => engine..onMessage = onMessage,
);

void main() {
  // 沙箱要读 assets/lx/lx-preload.js，得先把 binding 立起来。
  TestWidgetsFlutterBinding.ensureInitialized();

  test('六条链路各认自己的前缀，没启用脚本时一条都不接', () {
    final hub = hubOf(
      FakeEngine(),
      scripts: <LxScript>[scriptOf(enabled: false)],
    );
    for (final spec in hub.specs) {
      expect(spec.handles('wy:1'), isFalse);
      expect(spec.handles('qq:abc'), isFalse);
      expect(spec.handles('kg:hash'), isFalse);
      expect(spec.handles('kw:51685512'), isFalse);
      expect(spec.handles('mg:600123456'), isFalse);
      expect(spec.handles('bili:BV1GJ411x7h7:137649199'), isFalse);
      expect(spec.handles('b1'), isFalse);
    }
    expect(hub.specs.map((s) => s.id), <String>[
      'lx-wy',
      'lx-tx',
      'lx-kg',
      'lx-kw',
      'lx-mg',
      'lx-bili',
    ]);
    expect(hub.specs.every((s) => s.priority > 0), isTrue);
  });

  test('启用了脚本，音乐与 B 站前缀都接；听书 rid 不接', () {
    final hub = hubOf(FakeEngine());
    final byId = <String, dynamic>{for (final s in hub.specs) s.id: s};
    expect(byId['lx-wy'].handles('wy:1'), isTrue);
    expect(byId['lx-tx'].handles('qq:abc'), isTrue);
    expect(byId['lx-kg'].handles('kg:hash'), isTrue);
    expect(byId['lx-wy'].handles('b1'), isFalse);
    // 酷我音乐只能认带前缀的那套；裸数字是听书书号，交给听书链路。
    expect(byId['lx-kw'].handles('kw:51685512'), isTrue);
    expect(byId['lx-kw'].handles('51685512'), isFalse);
    expect(byId['lx-mg'].handles('mg:600123456'), isTrue);
    expect(byId['lx-bili'].handles('bili:BV1GJ411x7h7:137649199'), isTrue);
    expect(byId['lx-bili'].handles('bili:BV1GJ411x7h7'), isTrue);
    expect(byId['lx-bili'].handles('bili:not_a_bv:1'), isFalse);
  });

  test('kw 的 rid 翻成数字 songmid，脚本只认这一个值', () async {
    final engine = FakeEngine(
      sources: const <String, Object?>{
        'kw': {
          'actions': ['musicUrl'],
          'qualitys': ['128k', '320k', 'flac', 'hires'],
        },
      },
    );
    final hub = hubOf(engine);
    final link = await hub.musicUrl(
      lxSource: 'kw',
      rid: 'kw:51685512',
      quality: MusicQuality.flac,
    );
    expect(link.url, 'http://cdn.test/kw/flac');
    final info = engine.requests.single['info']! as Map;
    // ikun 那类脚本取 `musicInfo.hash ?? musicInfo.songmid`，两个都得填上。
    expect(info['songmid'], '51685512');
    expect(info['musicId'], '51685512');
    expect(info['hash'], '51685512');
  });

  test('mg 的 rid 取 contentId，丢掉版权号', () async {
    final engine = FakeEngine(
      sources: const <String, Object?>{
        'mg': {
          'actions': ['musicUrl'],
          'qualitys': ['128k', '320k', 'flac'],
        },
      },
    );
    final hub = hubOf(engine);
    await hub.musicUrl(
      lxSource: 'mg',
      rid: 'mg:600123456:700987654',
      quality: MusicQuality.k320,
    );
    final info = engine.requests.single['info']! as Map;
    expect(info['songmid'], '600123456');
    expect(info['hash'], '600123456');
  });

  test('wy 的 rid 翻成 musicId，档位按高到低问', () async {
    final engine = FakeEngine();
    final hub = hubOf(engine);
    final link = await hub.musicUrl(
      lxSource: 'wy',
      rid: 'wy:186016',
      quality: MusicQuality.master,
    );
    expect(link.url, 'http://cdn.test/wy/master');
    expect(link.quality, MusicQuality.master);
    final info = engine.requests.single['info']! as Map;
    expect(info['musicId'], 186016);
    // wy 脚本取链字段五花八门，四个 ID 字段都得给齐。
    expect(info['songmid'], 186016);
    expect(info['id'], 186016);
    expect(info['hash'], '186016');
  });

  test('脚本只声明 128k 时，请求母带会被筛掉、接过 128k', () async {
    final engine = FakeEngine(
      sources: const <String, Object?>{
        'wy': {
          'actions': ['musicUrl'],
          'qualitys': ['128k'],
        },
      },
    );
    final hub = hubOf(engine);
    final link = await hub.musicUrl(
      lxSource: 'wy',
      rid: 'wy:1',
      quality: MusicQuality.master,
    );
    expect(link.url, 'http://cdn.test/wy/128k');
    expect(link.quality, MusicQuality.k128);
    // 高出的档一次都没问过：能力表在宿主这层就挡住了。
    expect((engine.requests.single['info']! as Map)['type'], '128k');
  });

  test('脚本自报低一档，如实转述', () async {
    final engine = FakeEngine(servedType: 'flac');
    final hub = hubOf(engine);
    final link = await hub.musicUrl(
      lxSource: 'wy',
      rid: 'wy:1',
      quality: MusicQuality.master,
    );
    expect(link.quality, MusicQuality.flac);
  });

  test('第一条脚本不给，第二条接住', () async {
    final engine = FakeEngine(failOn: const <String>{'master', 'flac'});
    final hub = hubOf(
      engine,
      scripts: <LxScript>[
        scriptOf(name: '甲'),
        scriptOf(name: '乙'),
      ],
    );
    final link = await hub.musicUrl(
      lxSource: 'wy',
      rid: 'wy:1',
      quality: MusicQuality.master,
    );
    expect(link.quality, MusicQuality.k320);
    // 两条脚本 × 两档失败，第三档才成 —— 前四次全是乙/甲在 master、flac 上翻车。
    print('DEBUG types: ' + engine.requests.map((r) => (r['info'] as Map)['type']).join(',')); print('DEBUG names: ' + engine.requests.map((r) => r['source']).join(',')); expect(engine.requests.length, 6);
  });

  test('脚本起不来时报 network，并进冷却', () async {
    final engine = FakeEngine(mode: 'badInit');
    final hub = hubOf(engine);
    await expectLater(
      hub.musicUrl(lxSource: 'wy', rid: 'wy:1'),
      throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('脚本写坏了'),
        ),
      ),
    );
    expect(hub.errorOf(scriptOf().id), contains('脚本写坏了'));
    // 冷却期内不再把这条链路挂出来（一次失败都不再花）。
    expect(hub.declares('wy'), isFalse);
  });

  test('resetCooldowns 立刻清掉冷启失败冷却，允许重试', () async {
    final hub = hubOf(FakeEngine(mode: 'badInit'));
    await expectLater(
      hub.musicUrl(lxSource: 'wy', rid: 'wy:1'),
      throwsA(isA<Exception>()),
    );
    // 失败后整条链路冷却， declarations 会假装没脚本可用。
    expect(hub.declares('wy'), isFalse);

    hub.resetCooldowns();
    expect(hub.declares('wy'), isTrue);
    hub.dispose();
  });

  test('删掉脚本后链路立刻闭嘴，沙箱被释放', () async {
    final engine = FakeEngine();
    final hub = hubOf(engine);
    final spec = hub.specs.firstWhere((s) => s.id == 'lx-wy');
    await hub.musicUrl(lxSource: 'wy', rid: 'wy:1');
    expect(spec.handles('wy:1'), isTrue);

    hub.setScripts(const <LxScript>[]);
    expect(spec.handles('wy:1'), isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(engine.destroyed, isTrue);
    hub.dispose();
  });

  test('内容改了的脚本会重开沙箱，只改开关不会', () async {
    var built = 0;
    final hub = LxSourceHub(
      scripts: <LxScript>[scriptOf()],
      engineFactory: (onMessage) {
        built++;
        return FakeEngine()..onMessage = onMessage;
      },
    );
    await hub.musicUrl(lxSource: 'wy', rid: 'wy:1');
    expect(built, 1);

    // 关掉再打开：raw 没变，沙箱留着，不该白起一次 QuickJS。
    final before = hub.scripts.single;
    hub.setScripts(<LxScript>[before.copyWith(enabled: false)]);
    hub.setScripts(<LxScript>[before.copyWith(enabled: true)]);
    await hub.musicUrl(lxSource: 'wy', rid: 'wy:2');
    expect(built, 1);

    // 内容真的换了：老沙箱当场释放，下一次重新跑新代码。
    hub.setScripts(<LxScript>[before.copyWith(raw: '${before.raw}\n// v2')]);
    await hub.musicUrl(lxSource: 'wy', rid: 'wy:3');
    expect(built, 2);
    hub.dispose();
  });

  test('试跑一条脚本：能力表立刻可读，随后取链复用同一只沙箱', () async {
    var built = 0;
    final engine = FakeEngine();
    final hub = LxSourceHub(
      scripts: <LxScript>[scriptOf()],
      engineFactory: (onMessage) {
        built++;
        return engine..onMessage = onMessage;
      },
    );
    final probe = await hub.probe(hub.scripts.single);
    expect(probe.isReady, isTrue);
    expect(probe.summary, 'wy 最高 母带');
    expect(hub.known[scriptOf().id]!.keys, <String>['wy']);

    // 试跑已经把沙箱起好了：播放路径不该再冷启一次。
    await hub.musicUrl(lxSource: 'wy', rid: 'wy:1', quality: MusicQuality.flac);
    expect(built, 1);
    hub.dispose();
  });

  test('试跑失败：原因写成人话，并且立刻进冷却', () async {
    final hub = hubOf(FakeEngine(mode: 'badInit'));
    final probe = await hub.probe(hub.scripts.single);
    expect(probe.isReady, isFalse);
    expect(probe.summary, contains('跑不起来'));
    // LxScriptError(init): 这个类型前缀给人看没意义，剥掉。
    expect(probe.summary, isNot(contains('LxScriptError')));
    expect(probe.summary, contains('脚本写坏了'));
    expect(hub.declares('wy'), isFalse);
    hub.dispose();
  });

  test('脚本声明的平台本 App 没有，试跑结论直说用不上', () async {
    final hub = hubOf(
      FakeEngine(
        sources: const <String, Object?>{
          // git / local 不是曲库平台，GT 永远不接 —— 拿它当「用不上」的样本。
          'git': {
            'actions': ['musicUrl'],
            'qualitys': ['128k', 'flac', 'hires'],
          },
        },
      ),
    );
    final probe = await hub.probe(hub.scripts.single);
    expect(probe.summary, contains('git'));
    expect(probe.summary, contains('没有对应平台'));
    hub.dispose();
  });

  test('跑不起来的长栈只留第一行，副标题不会撑成一堵墙', () {
    const probe = LxScriptProbe.broken(
      'InternalError: stack overflow\n'
      '    at _setTimeout (<eval>:656)\n'
      '    at _setTimeout (<eval>:667)\n'
      '    at _setTimeout (<eval>:667)',
    );
    expect(probe.summary, '跑不起来：InternalError: stack overflow');

    // 单行但特别长的，也要截断，不能顶穿一行。
    final long = LxScriptProbe.broken('x' * 200);
    expect(long.summary.length, lessThanOrEqualTo('跑不起来：'.length + 81));
    expect(long.summary, endsWith('…'));
  });

  group('B 站作为 LX 音源（默认优先，缺失或失败回落原生兜底）', () {
    const biliRid = 'bili:BV1GJ411x7h7:137649199';

    SourceSpec fakeNativeBili(List<String> calls) => SourceSpec(
      id: 'bili.playurl',
      platform: '哔哩哔哩',
      name: 'DASH 音轨',
      desc: 'native fallback',
      seed: 90,
      accepts: BiliEndpoints.accepts,
      headers: BiliEndpoints.playHeaders,
      trustedMaster: true,
      fetch: (rid) async {
        calls.add(rid);
        return 'https://native.bili.test/$rid.m4s';
      },
    );

    test('bili rid 传给脚本的是 BV 号，不把 cid 塞进 hash，试跑摘要包含 bili', () async {
      final engine = FakeEngine(
        sources: const <String, Object?>{
          'bili': {
            'actions': ['musicUrl'],
            'qualitys': ['128k', '320k', 'flac', 'hires'],
          },
        },
      );
      final hub = hubOf(engine);
      final probe = await hub.probe(hub.scripts.single);
      expect(probe.isReady, isTrue);
      expect(probe.summary, 'bili 最高 Hi-Res');

      final link = await hub.musicUrl(
        lxSource: kLxBiliSource,
        rid: biliRid,
        quality: MusicQuality.k320,
      );
      expect(link.url, 'http://cdn.test/bili/320k');
      final info = engine.requests.single['info']! as Map;
      final musicInfo = info['musicInfo']! as Map;
      expect(musicInfo['songmid'], 'BV1GJ411x7h7');
      expect(musicInfo['musicId'], 'BV1GJ411x7h7');
      expect(musicInfo['id'], 'BV1GJ411x7h7');
      expect(musicInfo['bvid'], 'BV1GJ411x7h7');
      expect(musicInfo['cid'], '137649199');
      expect(musicInfo.containsKey('hash'), isFalse);
      hub.dispose();
    });

    test('调度器默认先走 lx-bili 并带 B 站播放头；脚本失败时自动回落 bili.playurl', () async {
      final nativeCalls = <String>[];
      final okHub = hubOf(
        FakeEngine(
          sources: const <String, Object?>{
            'bili': {
              'actions': ['musicUrl'],
              'qualitys': ['128k', '320k', 'flac', 'hires'],
            },
          },
        ),
      );
      final routerOk = SourceRouter(
        customSpecs: <SourceSpec>[fakeNativeBili(nativeCalls), ...okHub.specs],
        byteProbe: (_) async => 4000000,
      );
      final got = await routerOk.resolve(biliRid);
      expect(got.source.id, 'lx-bili');
      expect(got.url, 'http://cdn.test/bili/hires');
      expect(got.headers, BiliEndpoints.playHeaders);
      expect(nativeCalls, isEmpty);
      routerOk.dispose();
      okHub.dispose();

      // 脚本取链全部失败 → 自动回落原生 bili.playurl 兜底。
      final failHub = hubOf(
        FakeEngine(
          sources: const <String, Object?>{
            'bili': {
              'actions': ['musicUrl'],
              'qualitys': ['128k', '320k'],
            },
          },
          failOn: const <String>{'128k', '320k'},
        ),
      );
      final routerFail = SourceRouter(
        customSpecs: <SourceSpec>[
          fakeNativeBili(nativeCalls),
          ...failHub.specs,
        ],
        byteProbe: (_) async => 4000000,
      );
      final fallback = await routerFail.resolve(biliRid);
      expect(fallback.source.id, 'bili.playurl');
      expect(fallback.url, 'https://native.bili.test/$biliRid.m4s');
      expect(nativeCalls, <String>[biliRid]);
      routerFail.dispose();
      failHub.dispose();
    });

    test('无支持 bili 的脚本时跳过 lx-bili，直接走原生 bili.playurl 兜底', () async {
      final nativeCalls = <String>[];
      // 脚本只声明了 wy，没有声明 bili。
      final hub = hubOf(FakeEngine());
      await hub.probe(hub.scripts.single);
      expect(hub.declares(kLxBiliSource), isFalse);

      final router = SourceRouter(
        customSpecs: <SourceSpec>[fakeNativeBili(nativeCalls), ...hub.specs],
        byteProbe: (_) async => 4000000,
      );
      final resolved = await router.resolve(biliRid);
      expect(resolved.source.id, 'bili.playurl');
      expect(nativeCalls, <String>[biliRid]);
      router.dispose();
      hub.dispose();
    });
  });

  test('askScript 带 backgroundAttemptTimeout 时把 18s 传给沙箱而非默认 10s', () async {
    final engine = FakeEngine(httpRequestMode: true);
    final seen = <Duration>[];
    final hub = LxSourceHub(
      scripts: <LxScript>[scriptOf()],
      engineFactory: (onMessage) => engine..onMessage = onMessage,
      fetch: (request) async {
        seen.add(request.timeout);
        return const LxHttpResponse(statusCode: 200, body: 'ok');
      },
      mediaProbe: (_) async => null,
    );
    expect(hub.attemptTimeout, const Duration(seconds: 10));
    expect(hub.backgroundAttemptTimeout, const Duration(seconds: 18));

    final ask = await hub.askScript(
      script: hub.scripts.single,
      platform: MusicPlatform.netease,
      rid: 'wy:1',
      tier: MusicQuality.flac,
      timeout: hub.backgroundAttemptTimeout,
    );
    expect(ask.error, isNull);
    expect(seen, hasLength(1));
    // 没显式写 timeout 的脚本 HTTP 应拿到 18s 预算，而不是默认的 6s/10s。
    expect(seen.single, const Duration(seconds: 18));
    hub.dispose();
  });
}
