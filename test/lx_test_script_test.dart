import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/source.dart';

import 'lx_fake_engine.dart';

LxScript scriptOf({String name = '测试源', String author = '本地'}) =>
    LxScript.parse(
      '/* @name ' + name + '\n * @author ' + author + ' */\n// body',
    )!;

LxSourceHub hubOf(
  FakeEngine engine, {
  Future<MediaProbe?> Function(String url)? mediaProbe,
}) => LxSourceHub(
  scripts: <LxScript>[scriptOf()],
  engineFactory: (onMessage) => engine..onMessage = onMessage,
  mediaProbe: mediaProbe,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('testScript 成功时回报直链、档位与耗时', () async {
    final engine = FakeEngine(servedType: '320k');
    final hub = hubOf(engine);
    final got = await hub.testScript(
      scriptOf(),
      lxSource: 'wy',
      rid: 'wy:186016',
      quality: MusicQuality.master,
    );
    expect(got.ok, isTrue);
    expect(got.url, 'http://cdn.test/wy/master');
    // 脚本回报 320k：宿主按它折算，不照抄请求档（宁可少说也不谎报）。
    expect(got.served, MusicQuality.k320);
    expect(got.error, isNull);
    // 脚本读的是 info.musicInfo，顶层那份只是兼容。
    final info = engine.requests.single['info'] as Map;
    expect((info['musicInfo'] as Map)['musicId'], 186016);
    expect(info['type'], 'master');
  });

  test('testScript 失败只回一行原因，不写冷却、不挡住下一次', () async {
    final engine = FakeEngine(failOn: <String>{'master'});
    final hub = hubOf(engine);
    final bad = await hub.testScript(
      scriptOf(),
      lxSource: 'wy',
      rid: 'wy:1',
      quality: MusicQuality.master,
    );
    expect(bad.ok, isFalse);
    expect(bad.url, isNull);
    expect(bad.error, contains('付费'));
    // 换一档再问同一个 hub：还愿意干活，说明没被这次失败判死。
    final again = await hub.testScript(
      scriptOf(),
      lxSource: 'wy',
      rid: 'wy:2',
      quality: MusicQuality.k320,
    );
    expect(again.ok, isTrue);
    expect(engine.requests.length, 2);
  });

  test('tiersFor 汇总启用脚本真声明的档位，从高到低', () async {
    final engine = FakeEngine();
    final hub = hubOf(engine);
    // 还没试跑：能力表空，退回平台全档，菜单不会空。
    expect(hub.tiersFor('wy').first, MusicQuality.master);
    await hub.probe(scriptOf());
    expect(hub.tiersFor('wy'), <MusicQuality>[
      MusicQuality.master,
      MusicQuality.flac,
      MusicQuality.k320,
      MusicQuality.k128,
    ]);
  });

  test('把歌名歌手时长一起交给脚本，靠站内搜的脚本才有得搜', () async {
    final engine = FakeEngine();
    final hub = hubOf(engine);
    await hub.testScript(
      scriptOf(),
      lxSource: 'wy',
      rid: 'wy:186016',
      quality: MusicQuality.k320,
      name: '晴天',
      singer: '周杰伦',
      seconds: 269,
    );
    final info = engine.requests.single['info'] as Map;
    final musicInfo = info['musicInfo'] as Map;
    expect(musicInfo['name'], '晴天');
    expect(musicInfo['singer'], '周杰伦');
    expect(musicInfo['artist'], '周杰伦');
    expect(musicInfo['interval'], '269');
  });

  test('脚本说给了 Master 但内容是 16bit FLAC：判档位不符，不打勾', () async {
    final engine = FakeEngine(servedType: 'master');
    final hub = hubOf(
      engine,
      mediaProbe: (url) async => const MediaProbe(
        bytes: 3145728,
        format: 'flac',
        sampleRate: 44100,
        bits: 16,
        channels: 2,
      ),
    );
    final got = await hub.testScript(
      scriptOf(),
      lxSource: 'wy',
      rid: 'wy:186016',
      quality: MusicQuality.master,
    );
    expect(got.ok, isFalse);
    expect(got.mismatch, contains('Master'));
    expect(got.format, 'flac');
    // 健康度与这一次试跑同结论：脚本页能照着压暗那一行。
    final health = hub.healthOf(scriptOf().id);
    expect(health, isNotNull);
    expect(health!.ok, isFalse);
    expect(health.mismatch, got.mismatch);
  });

  test('试跑探到真实体积：24bit/96k 45MB 才算 Master 通过', () async {
    final engine = FakeEngine(servedType: 'master');
    final hub = hubOf(
      engine,
      mediaProbe: (url) async => const MediaProbe(
        bytes: 47185920,
        format: 'flac',
        sampleRate: 96000,
        bits: 24,
        channels: 2,
      ),
    );
    final got = await hub.testScript(
      scriptOf(),
      lxSource: 'wy',
      rid: 'wy:186016',
      quality: MusicQuality.master,
    );
    expect(got.ok, isTrue);
    expect(got.mismatch, isNull);
    expect(got.bytes, 47185920);
    expect(got.format, 'flac');
    expect(hub.healthOf(scriptOf().id)!.ok, isTrue);
  });

  test('rid 不是该平台的标识时直接说明，不去起沙箱', () async {
    final engine = FakeEngine();
    final hub = hubOf(engine);
    final got = await hub.testScript(
      scriptOf(),
      lxSource: 'wy',
      rid: 'kg:abc',
      quality: MusicQuality.k320,
    );
    expect(got.ok, isFalse);
    expect(got.error, contains('不是 wy 的曲目标识'));
    expect(engine.requests, isEmpty);
  });
}
