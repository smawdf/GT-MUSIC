import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/cross_source.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/source.dart';

/// 跨平台换源：档位在外层、平台在内层。
///
/// 这里只测顺序与判定，不碰真源站：链路是假的（[SourceSpec.fetchExact] 记账），
/// 搜索也是假的（[CrossSearch] 直接给表）。真实取链由各平台的专项测试负责。
void main() {
  late List<String> calls;
  late Set<String> broken;

  setUp(() {
    calls = <String>[];
    broken = <String>{};
  });

  SourceSpec fakeSpec(
    MusicPlatform platform, {
    MusicQuality? served,
    bool withExact = true,
  }) {
    final id = 'fake-${platform.id}';
    Future<SourceLink> go(String rid, MusicQuality q) async {
      calls.add('$id|$rid|${q.id}');
      if (broken.contains('${platform.id}|${q.id}')) {
        throw const SourceException('链路挂了');
      }
      return SourceLink(
        'https://$id.test/$rid/${q.id}.mp3',
        quality: served ?? q,
      );
    }

    return SourceSpec(
      id: id,
      platform: platform.label,
      name: id,
      desc: id,
      seed: 50,
      // 关掉假源字节探测：这层的 URL 是编的，探不到字节数会白等一轮超时。
      trustedMaster: true,
      accepts: (rid) => MusicPlatform.fromRid(rid) == platform,
      fetch: (rid) async => 'https://$id.test/$rid/any.mp3',
      fetchQuality: (rid, q) async {
        calls.add('$id|$rid|${q.id}');
        return SourceLink('https://$id.test/$rid/${q.id}.mp3', quality: q);
      },
      fetchExact: withExact ? go : null,
    );
  }

  SourceRouter routerFor({bool withExact = true, MusicQuality? served}) {
    return SourceRouter(
      customSpecs: <SourceSpec>[
        for (final p in MusicPlatform.values)
          fakeSpec(p, served: served, withExact: withExact),
      ],
    );
  }

  MusicSong songOf(
    MusicPlatform platform,
    String name, {
    String artist = '周杰伦',
    int seconds = 299,
    String? rid,
  }) {
    return MusicSong(
      id: 186016,
      name: name,
      artist: artist,
      seconds: seconds,
      source: platform,
      rid: rid ?? '${platform.id}:186016',
    );
  }

  CrossSearch searcher(List<MusicSong> songs) {
    return (platform, keyword) async {
      calls.add('search|${platform.id}|$keyword');
      return <MusicSong>[
        for (final s in songs)
          if (s.source == platform) s,
      ];
    };
  }

  const request = CrossSourceRequest(
    title: '七里香',
    artist: '周杰伦 / 杨瑞代',
    homeRid: 'wy:186016',
    wanted: MusicQuality.flac,
    seconds: 299,
  );

  test('先换平台：QQ 这一档拿不到就先问酷狗，不先降档', () async {
    broken.add('qq|flac');
    final resolver = CrossSourceResolver(
      router: routerFor(),
      search: searcher(<MusicSong>[
        songOf(MusicPlatform.qq, '七里香'),
        songOf(MusicPlatform.kugou, '七里香', rid: 'kg:HASH'),
      ]),
    );

    final hit = await resolver.resolve(request);

    expect(hit.platform, MusicPlatform.kugou);
    expect(hit.rid, 'kg:HASH');
    expect(hit.tier, MusicQuality.flac);
    expect(hit.resolved.quality, MusicQuality.flac);
    // 关键顺序：两次 flac，中间没有 qq 的 320k。
    expect(calls.where((c) => c.startsWith('fake-')).toList(), <String>[
      'fake-qq|qq:186016|flac',
      'fake-kg|kg:HASH|flac',
    ]);
    expect(calls.first, 'search|qq|七里香 周杰伦');
  });

  test('同一档每个平台都问过，才降下一档重走一遍', () async {
    broken.addAll(<String>['qq|flac', 'kg|flac']);
    final resolver = CrossSourceResolver(
      router: routerFor(),
      search: searcher(<MusicSong>[
        songOf(MusicPlatform.qq, '七里香'),
        songOf(MusicPlatform.kugou, '七里香', rid: 'kg:HASH'),
      ]),
    );

    final hit = await resolver.resolve(request);

    expect(hit.platform, MusicPlatform.qq);
    expect(hit.tier, MusicQuality.k320);
    expect(calls.where((c) => c.startsWith('fake-')).toList(), <String>[
      'fake-qq|qq:186016|flac',
      'fake-kg|kg:HASH|flac',
      'fake-qq|qq:186016|320k',
    ]);
  });

  test('酷我/咪咕现在七档齐全：母带真去问，失败才按档位链降下来', () async {
    // 能力面已与界面选择面对齐：酷我 ZPLY/ZPGA501、咪咕 ZPLY/Z3D 都能要到
    // 母带与全景声。supports() 是能力面的判据，换源循环据此决定是否发请求。
    expect(MusicQuality.supports(MusicPlatform.kuwo, MusicQuality.master), isTrue);
    expect(MusicQuality.supports(MusicPlatform.migu, MusicQuality.atmos), isTrue);

    const high = CrossSourceRequest(
      title: '七里香',
      artist: '周杰伦',
      homeRid: 'wy:186016',
      wanted: MusicQuality.master,
      seconds: 299,
    );

    // 先看正常路径：酷我这一档拿得到，就不该再降档、也不该去问咪咕。
    final ok = CrossSourceResolver(
      router: routerFor(),
      search: searcher(<MusicSong>[
        songOf(MusicPlatform.kuwo, '七里香', rid: 'kw:186016'),
        songOf(MusicPlatform.migu, '七里香', rid: 'mg:186016'),
      ]),
    );
    final hit = await ok.resolve(high);
    expect(hit.platform, MusicPlatform.kuwo);
    expect(hit.tier, MusicQuality.master);
    expect(calls.where((c) => c.startsWith('fake-')).toList(), <String>[
      'fake-kw|kw:186016|master',
    ]);

    // 再看失败路径：把酷我/咪咕的 master 和全景声都弄挂，按 ladderFor 的
    // 档位顺序（master → hires，全景声不顶母带）先问完两家再降到 hires。
    calls.clear();
    broken.addAll(<String>[
      'kw|master', 'mg|master', 'kw|atmos', 'mg|atmos',
    ]);
    final degraded = CrossSourceResolver(
      router: routerFor(),
      search: searcher(<MusicSong>[
        songOf(MusicPlatform.kuwo, '七里香', rid: 'kw:186016'),
        songOf(MusicPlatform.migu, '七里香', rid: 'mg:186016'),
      ]),
    );
    final fallbackHit = await degraded.resolve(high);
    expect(fallbackHit.platform, MusicPlatform.kuwo);
    expect(fallbackHit.tier, MusicQuality.hires);
    expect(calls.where((c) => c.startsWith('fake-')).toList(), <String>[
      'fake-kw|kw:186016|master',
      'fake-mg|mg:186016|master',
      'fake-kw|kw:186016|hires',
    ]);
  });

  test('搜到的不是同一首就不换，宁可失败也不顶另一首', () async {
    final resolver = CrossSourceResolver(
      router: routerFor(),
      search: searcher(<MusicSong>[
        songOf(MusicPlatform.qq, '七里香2'),
        songOf(MusicPlatform.kugou, '晴天'),
      ]),
    );

    await expectLater(
      resolver.resolve(request),
      throwsA(
        isA<SourceException>().having(
          (e) => e.message,
          'message',
          contains('别的平台都没有这一首'),
        ),
      ),
    );
    expect(calls.where((c) => c.startsWith('fake-')), isEmpty);
  });

  test('同一首但时长差太远不认（同名不同版本）', () async {
    final resolver = CrossSourceResolver(
      router: routerFor(),
      search: searcher(<MusicSong>[
        songOf(MusicPlatform.qq, '七里香', seconds: 420),
        songOf(MusicPlatform.kugou, '七里香', seconds: 299, rid: 'kg:HASH'),
      ]),
    );

    final hit = await resolver.resolve(request);

    expect(hit.platform, MusicPlatform.kugou);
    expect(calls.where((c) => c.startsWith('fake-qq|')), isEmpty);
  });

  test('预算用完就停手，不留一屏超时', () async {
    broken.addAll(<String>['qq|flac', 'kg|flac', 'qq|320k', 'kg|320k']);
    final resolver = CrossSourceResolver(
      router: routerFor(),
      maxRequests: 2,
      search: searcher(<MusicSong>[
        songOf(MusicPlatform.qq, '七里香'),
        songOf(MusicPlatform.kugou, '七里香', rid: 'kg:HASH'),
      ]),
    );

    await expectLater(
      resolver.resolve(request),
      throwsA(
        isA<SourceException>().having(
          (e) => e.message,
          'message',
          contains('换源预算用完（2 次）'),
        ),
      ),
    );
    expect(calls.where((c) => c.startsWith('fake-')).length, 2);
  });

  test('只开了原平台就没地方可换，直接说清', () async {
    final resolver = CrossSourceResolver(
      router: routerFor(),
      search: searcher(const <MusicSong>[]),
    );

    await expectLater(
      resolver.resolve(
        request,
        platforms: const <MusicPlatform>[MusicPlatform.netease],
      ),
      throwsA(
        isA<SourceException>().having(
          (e) => e.message,
          'message',
          contains('没有别的平台可换'),
        ),
      ),
    );
  });

  test('原平台不在换源名单里重试：顺序里先被剔掉', () async {
    final resolver = CrossSourceResolver(
      router: routerFor(),
      search: searcher(<MusicSong>[
        songOf(MusicPlatform.netease, '七里香'),
        songOf(MusicPlatform.qq, '七里香'),
      ]),
    );

    final hit = await resolver.resolve(request);

    expect(hit.platform, MusicPlatform.qq);
    // 网易云（原平台）连搜都不搜：它的链路早被调用方撞完了。
    expect(calls.any((c) => c == 'search|wy|七里香 周杰伦'), isFalse);
    expect(hit.rid, 'qq:186016');
  });

  test('链路如实回报：请求无损实际给到 320k，两个字段各说各的', () async {
    final resolver = CrossSourceResolver(
      router: routerFor(served: MusicQuality.k320),
      search: searcher(<MusicSong>[songOf(MusicPlatform.qq, '七里香')]),
    );

    final hit = await resolver.resolve(request);

    expect(hit.tier, MusicQuality.flac);
    expect(hit.resolved.quality, MusicQuality.k320);
  });

  test('链路没有 exact 入口就退回带档位入口，档位照样传下去', () async {
    final resolver = CrossSourceResolver(
      router: routerFor(withExact: false),
      search: searcher(<MusicSong>[songOf(MusicPlatform.qq, '七里香')]),
    );

    final hit = await resolver.resolve(request);

    expect(hit.platform, MusicPlatform.qq);
    expect(hit.tier, MusicQuality.flac);
    expect(calls.where((c) => c.startsWith('fake-')).toList(), <String>[
      'fake-qq|qq:186016|flac',
    ]);
  });

  test('关键词只带第一位歌手，合唱串不会把搜索打到零', () {
    expect(request.keyword, '七里香 周杰伦');
    expect(
      const CrossSourceRequest(
        title: '晴天',
        artist: '周杰伦',
        homeRid: 'wy:1',
        wanted: MusicQuality.flac,
      ).keyword,
      '晴天 周杰伦',
    );
    expect(
      const CrossSourceRequest(
        title: '晴天',
        artist: '',
        homeRid: 'wy:1',
        wanted: MusicQuality.flac,
      ).keyword,
      '晴天',
    );
    // 有些平台的歌手字段直接填成歌名，重复一遍只会把结果搜没。
    expect(
      const CrossSourceRequest(
        title: '晴天',
        artist: '晴天',
        homeRid: 'wy:1',
        wanted: MusicQuality.flac,
      ).keyword,
      '晴天',
    );
  });
}
