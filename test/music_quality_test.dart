// 「按平台默认音质」的契约：偏好怎么落盘、档位怎么降、缓存怎么认档。
//
// 三条不许悄悄变坏的：
//   1. 档位只往下退（用户选 320k 就是不想付无损流量）；
//   2. 缓存按「请求档位」命中 —— 否则改完设置还在播上一档的直链；
//   3. 没有档位的链路（听书、规则源、自建库）行为完全不变。
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/source.dart';
import 'package:shared_preferences/shared_preferences.dart';

SourceSpec qualitySpec(
  String id,
  List<MusicQuality> calls, {
  MusicQuality? cap,
}) => SourceSpec(
  id: id,
  platform: 'p',
  name: id,
  desc: 'd',
  seed: 50,
  fetch: (rid) async => 'https://cdn/$rid.mp3',
  fetchQuality: (rid, quality) async {
    calls.add(quality);
    final actual = cap == null || quality.rank <= cap.rank ? quality : cap;
    return SourceLink('https://cdn/$rid-${actual.id}.mp3', quality: actual);
  },
);

SourceSpec plainSpec(String id) => SourceSpec(
  id: id,
  platform: 'p',
  name: id,
  desc: 'd',
  seed: 50,
  fetch: (rid) async => 'https://cdn/$rid.mp3',
);

Future<int?> bigProbe(String url) async => 24 * 1024 * 1024;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('MusicQuality', () {
    test('全平台统一用 app 现有的七档', () {
      for (final p in MusicPlatform.values) {
        expect(MusicQuality.tiersOf(p), MusicQuality.appTiers, reason: '$p');
        expect(MusicQuality.highestOf(p), MusicQuality.master, reason: '$p');
      }
    });

    test('ladderFor 只含该平台拿得到的、自己以下的档', () {
      expect(
        MusicQuality.ladderFor(MusicPlatform.netease, MusicQuality.flac),
        <MusicQuality>[MusicQuality.flac, MusicQuality.k320, MusicQuality.k128],
      );
      expect(
        MusicQuality.ladderFor(MusicPlatform.netease, MusicQuality.k320),
        <MusicQuality>[MusicQuality.k320, MusicQuality.k128],
      );
      expect(
        MusicQuality.ladderFor(MusicPlatform.netease, MusicQuality.k128),
        <MusicQuality>[MusicQuality.k128],
      );
      expect(
        MusicQuality.ladderFor(MusicPlatform.kugou, MusicQuality.hires),
        <MusicQuality>[
          MusicQuality.hires,
          MusicQuality.flac24bit,
          MusicQuality.flac,
          MusicQuality.k320,
          MusicQuality.k128,
        ],
      );
      expect(
        MusicQuality.ladderFor(MusicPlatform.netease, MusicQuality.hires),
        <MusicQuality>[
          MusicQuality.hires,
          MusicQuality.flac24bit,
          MusicQuality.flac,
          MusicQuality.k320,
          MusicQuality.k128,
        ],
        reason: '统一七档后 Hi-Res 也照试，拿不到再往下退',
      );
      expect(
        MusicQuality.ladderFor(MusicPlatform.netease, MusicQuality.master),
        <MusicQuality>[
          MusicQuality.master,
          MusicQuality.hires,
          MusicQuality.flac24bit,
          MusicQuality.flac,
          MusicQuality.k320,
          MusicQuality.k128,
        ],
        reason: '母带取不到就沿七档往下退；全景声只在被选中时才试',
      );
      expect(
        MusicQuality.ladderFor(MusicPlatform.netease, MusicQuality.atmos),
        <MusicQuality>[
          MusicQuality.atmos,
          MusicQuality.flac,
          MusicQuality.k320,
          MusicQuality.k128,
        ],
        reason: '自己选了全景声就从它起手，退也只退到无损',
      );
      expect(
        MusicQuality.ladderFor(MusicPlatform.kugou, MusicQuality.master),
        <MusicQuality>[
          MusicQuality.master,
          MusicQuality.hires,
          MusicQuality.flac24bit,
          MusicQuality.flac,
          MusicQuality.k320,
          MusicQuality.k128,
        ],
      );
    });

    test('tryOf 认认得的 id，认不出回 null', () {
      expect(MusicQuality.tryOf('320k'), MusicQuality.k320);
      expect(MusicQuality.tryOf('hires'), MusicQuality.hires);
      expect(MusicQuality.tryOf('master'), MusicQuality.master);
      expect(MusicQuality.tryOf('atmos'), MusicQuality.atmos);
      expect(MusicQuality.tryOf(null), isNull);
    });
  });

  group('MusicQualityPrefs', () {
    test('从没设置过 = 全按默认，落盘为空串', () {
      final prefs = MusicQualityPrefs.decode(null);
      expect(prefs.of(MusicPlatform.netease), MusicQuality.flac);
      // QQ 默认按无损请求；真拿不到再由链路沿 ladder 降级并在界面标实际档位。
      expect(prefs.of(MusicPlatform.qq), MusicQuality.flac);
      expect(prefs.of(MusicPlatform.kugou), MusicQuality.k320);
      expect(prefs.encode(), isEmpty);
    });

    test('与默认相同的档不落盘，改回默认即从串里消失', () {
      var prefs = MusicQualityPrefs.initial.withQuality(
        MusicPlatform.netease,
        MusicQuality.k128,
      );
      expect(prefs.encode(), 'wy:128k');
      // flac 是 QQ 的默认档，选它等于没改，不该落盘。
      prefs = prefs.withQuality(MusicPlatform.qq, MusicQuality.k128);
      expect(prefs.encode(), 'wy:128k,qq:128k');
      prefs = prefs.withQuality(MusicPlatform.qq, MusicQuality.flac);
      expect(prefs.encode(), 'wy:128k');
      prefs = prefs.withQuality(MusicPlatform.qq, MusicQuality.k320);
      expect(prefs.encode(), 'wy:128k,qq:320k');
    });

    test('decode 丢掉认不出的键值，坏项不拖垮另一项', () {
      final prefs = MusicQualityPrefs.decode('xx:flac,wy:920k,qq:128k');
      expect(prefs.of(MusicPlatform.netease), MusicQuality.flac);
      expect(prefs.of(MusicPlatform.qq), MusicQuality.k128);
      expect(MusicQualityPrefs.decode('   ').encode(), isEmpty);
    });

    test('decode 不再按平台过滤档位：表上七档都能存下来', () {
      // 用户要「级别够全」：选 wy:hires 也照存，换链时按 ladderFor 自然降级。
      final prefs = MusicQualityPrefs.decode('wy:hires,kg:hires');
      expect(prefs.of(MusicPlatform.netease), MusicQuality.hires);
      expect(prefs.of(MusicPlatform.kugou), MusicQuality.hires);
      expect(prefs.encode(), 'wy:hires,kg:hires');
      // 降级落在链路里：网易云没有 hires，就从它能给的最高档往下试。
      expect(
        MusicQuality.ladderFor(MusicPlatform.netease, MusicQuality.hires),
        <MusicQuality>[
          MusicQuality.hires,
          MusicQuality.flac24bit,
          MusicQuality.flac,
          MusicQuality.k320,
          MusicQuality.k128,
        ],
      );
    });

    test('母带能落盘、能读回（默认是无损，所以它算「改过」）', () {
      final prefs = MusicQualityPrefs.initial.withQuality(
        MusicPlatform.netease,
        MusicQuality.master,
      );
      expect(prefs.encode(), 'wy:master');
      expect(
        MusicQualityPrefs.decode(prefs.encode()).of(MusicPlatform.netease),
        MusicQuality.master,
      );
      expect(
        MusicQualityPrefs.decode('qq:master').encode(),
        'qq:master',
        reason: 'QQ 也能选母带：存的是「想要哪一档」，QQ 拿不到就退到它的无损',
      );
      expect(
        MusicQuality.ladderFor(MusicPlatform.qq, MusicQuality.master),
        <MusicQuality>[
          MusicQuality.master,
          MusicQuality.hires,
          MusicQuality.flac24bit,
          MusicQuality.flac,
          MusicQuality.k320,
          MusicQuality.k128,
        ],
      );
    });

    test('全景声在任何平台都能落盘，拿不到就在链路里退档', () {
      final prefs = MusicQualityPrefs.initial.withQuality(
        MusicPlatform.netease,
        MusicQuality.atmos,
      );
      expect(prefs.encode(), 'wy:atmos');
      expect(
        MusicQualityPrefs.decode('wy:atmos').of(MusicPlatform.netease),
        MusicQuality.atmos,
      );
      expect(MusicQualityPrefs.decode('qq:atmos').encode(), 'qq:atmos');
      expect(MusicQualityPrefs.decode('kg:atmos').encode(), 'kg:atmos');
      // 全景声不拿它垫背：QQ 从无损起往下退，不会试着「用全景声顶」。
      expect(
        MusicQuality.ladderFor(MusicPlatform.qq, MusicQuality.atmos),
        <MusicQuality>[
          MusicQuality.atmos,
          MusicQuality.flac,
          MusicQuality.k320,
          MusicQuality.k128,
        ],
      );
    });

    test('forRid：音乐有档位，听书取链没有', () {
      final prefs = MusicQualityPrefs.decode('wy:320k');
      expect(prefs.forRid('wy:123'), MusicQuality.k320);
      expect(prefs.forRid('qq:12_34'), MusicQuality.flac);
      // 酷我音乐的 rid 带 kw: 前缀，能解析出平台，也就吃得到档位偏好。
      expect(prefs.forRid('kw:51685512'), MusicQuality.k320);
      // 裸数字是听书书号，没有档位可选。
      expect(prefs.forRid('51685512'), isNull);
      expect(prefs.forRid('[REDACTED]'), isNull);
    });

    test('summary 列全有得选的平台（酷我 2026-11-06 起在列）', () {
      expect(
        MusicQualityPrefs.initial.summary(),
        '网易云 无损 · QQ音乐 无损 · 酷狗 320k · 酷我音乐 320k · 咪咕音乐 320k',
      );
      // 五个音乐平台都在列（咪咕 2026-11-05 起走 lx-mg，档位可切）。
      expect(MusicQualityPrefs.selectable.length, 5);
      expect(MusicQualityPrefs.selectable.contains(MusicPlatform.migu), isTrue);
    });
  });

  group('音质表（表上那七行）', () {
    test('displayOrder 是招牌顺序，七档一个不落', () {
      expect(MusicQuality.displayOrder, <MusicQuality>[
        MusicQuality.master,
        MusicQuality.atmos,
        MusicQuality.hires,
        MusicQuality.flac24bit,
        MusicQuality.flac,
        MusicQuality.k320,
        MusicQuality.k128,
      ]);
      // 一个不落：枚举里每一档都在表上，表上也没有枚举外的值。
      expect(MusicQuality.displayOrder.toSet(), MusicQuality.values.toSet());
    });

    test('每档都有小牌写法，且与 label 分开', () {
      expect(MusicQuality.values.map((q) => q.code).toList(), <String>[
        'Master',
        'Hi-Res',
        '24Bit',
        'Atmos',
        'FLAC',
        '320K',
        '128K',
      ]);
      // 小牌是招牌（英文缩写 + 单位），label 是句子里的词。
      expect(MusicQuality.master.label, '母带');
      expect(MusicQuality.k320.label, '320k');
    });

    test('每个平台的档位表都是七档的子集（表上不许冒出平台没有的新档）', () {
      for (final p in MusicQuality.byPlatform.keys) {
        for (final q in MusicQuality.tiersOf(p)) {
          expect(
            MusicQuality.displayOrder.contains(q),
            isTrue,
            reason: '$p 的 $q 不在音质表上',
          );
        }
      }
    });
  });

  group('SourceRouter 带档位解析', () {
    test('按请求档位换链，回报实际档位', () async {
      final calls = <MusicQuality>[];
      final router = SourceRouter(
        customSpecs: [qualitySpec('q', calls)],
        byteProbe: bigProbe,
      );

      final r = await router.resolve('wy:1', quality: MusicQuality.k320);
      expect(r.quality, MusicQuality.k320);
      expect(r.url, 'https://cdn/wy:1-320k.mp3');
      expect(calls, <MusicQuality>[MusicQuality.k320]);
    });

    test('同档命中缓存不再换链，换档必须重换', () async {
      final calls = <MusicQuality>[];
      final router = SourceRouter(
        customSpecs: [qualitySpec('q', calls)],
        byteProbe: bigProbe,
      );

      await router.resolve('wy:1', quality: MusicQuality.flac);
      await router.resolve('wy:1', quality: MusicQuality.flac);
      expect(calls, <MusicQuality>[MusicQuality.flac]);

      await router.resolve('wy:1', quality: MusicQuality.k128);
      expect(calls, <MusicQuality>[MusicQuality.flac, MusicQuality.k128]);
      expect(router.hasCached('wy:1', quality: MusicQuality.k128), isTrue);
      expect(router.hasCached('wy:1', quality: MusicQuality.k320), isFalse);
    });

    test('平台只给低档时如实回报低档', () async {
      final router = SourceRouter(
        customSpecs: [
          qualitySpec('q', <MusicQuality>[], cap: MusicQuality.k128),
        ],
        byteProbe: bigProbe,
      );

      final r = await router.resolve('wy:2', quality: MusicQuality.flac);
      expect(r.quality, MusicQuality.k128);
    });

    test('没有档位的链路行为不变，quality 为空', () async {
      final router = SourceRouter(
        customSpecs: [plainSpec('plain')],
        byteProbe: bigProbe,
      );

      final r = await router.resolve('[REDACTED]', quality: MusicQuality.flac);
      expect(r.quality, isNull);
      expect(r.url, 'https://cdn/[REDACTED].mp3');
    });

    test('markAudioLoaded 保留请求档位，之后同档仍命中缓存', () async {
      final calls = <MusicQuality>[];
      final router = SourceRouter(
        customSpecs: [qualitySpec('q', calls)],
        byteProbe: bigProbe,
      );

      final r = await router.resolve('wy:3', quality: MusicQuality.flac);
      router.markAudioLoaded(
        r.source.id,
        r.url,
        'wy:3',
        r.ms,
        wanted: MusicQuality.flac,
        actual: r.quality,
      );
      expect(router.hasCached('wy:3', quality: MusicQuality.flac), isTrue);
      expect(router.hasCached('wy:3', quality: MusicQuality.k128), isFalse);
    });
  });
}
