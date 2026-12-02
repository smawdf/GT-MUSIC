import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_fallback.dart';

/// 只认路径的假网络：不碰真实 HTTP，索引和歌词都从内存里给。
class _FakeTransport implements TextTransport {
  _FakeTransport({required this.index, required this.files});

  final Map<String, Object?> index;
  final Map<String, String> files;
  final List<String> hits = <String>[];

  @override
  Future<String?> getText(Uri uri) async {
    hits.add(uri.path);
    if (uri.path.endsWith('/songs.json')) return jsonEncode(index);
    return files[uri.path];
  }
}

const String _ttml = '''<tt><body><div>
<p begin="1.000" end="3.000"><span begin="1.000" end="1.500">逐</span><span begin="1.500" end="2.000">字</span></p>
<p begin="3.000" end="5.000"><span begin="3.000" end="3.500">第</span><span begin="3.500" end="4.000">二</span></p>
</div></body></tt>''';

Map<String, Object?> _index(List<Map<String, Object?>> songs) =>
    <String, Object?>{'schemaVersion': 2, 'songs': songs};

void main() {
  setUp(clearLunabeatCatalogCache);

  group('LunabeatFetcher.pickSong', () {
    final songs = <Map<String, Object?>>[
      <String, Object?>{
        'title': '晴天',
        'artists': <String>['周杰伦'],
        'path': 'lyrics/aa/1.ttml',
      },
      <String, Object?>{
        'title': '晴天 (Live)',
        'artists': <String>['周杰伦'],
        'path': 'lyrics/bb/2.ttml',
      },
      <String, Object?>{
        'title': '晴天',
        'artists': <String>['某翻唱'],
        'path': 'lyrics/cc/3.ttml',
      },
    ];

    test('标题完全相同 + 歌手对上，赢过同名翻唱和 Live 版', () {
      final pick = LunabeatFetcher.pickSong(
        songs,
        const LyricQuery(title: '晴天', artist: '周杰伦'),
      );
      expect(pick?['path'], 'lyrics/aa/1.ttml');
    });

    test('标点 / 空白 / 括号不影响匹配', () {
      final pick = LunabeatFetcher.pickSong(
        songs,
        const LyricQuery(title: '《晴天》'),
      );
      expect(pick, isNotNull);
      expect(pick?['path'].toString(), startsWith('lyrics/'));
    });

    test('标题只是前缀、歌手是别人，不硬凑成同一首', () {
      // 实测（2026-11-23）：查「万里长城永不倒」(叶振棠 / 霍元甲主题曲)，
      // 索引里唯一的候选是 GAI《万里长城》，标题正好是前缀、歌手两个人。
      final realWorld = <Map<String, Object?>>[
        <String, Object?>{
          'title': '万里长城',
          'artists': <String>['GAI'],
          'path': 'lyrics/mm/9.ttml',
        },
      ];
      expect(
        LunabeatFetcher.pickSong(
          realWorld,
          const LyricQuery(title: '万里长城永不倒 (Live)', artist: '香港中乐团、叶振棠'),
        ),
        isNull,
        reason: '前缀 + 歌手不符 = 另一首歌，摆上去整屏都是别人的词',
      );
      // 同一个条目，歌手对得上就收 —— 那才是「同一首歌的另一种标题写法」。
      expect(
        LunabeatFetcher.pickSong(
          realWorld,
          const LyricQuery(title: '万里长城永不倒', artist: 'GAI'),
        )?['path'],
        'lyrics/mm/9.ttml',
      );
    });

    test('完全同名不看歌手：索引里只有原唱、手里是翻唱也得给词', () {
      final pick = LunabeatFetcher.pickSong(
        songs,
        const LyricQuery(title: '晴天', artist: '某路人'),
      );
      expect(pick, isNotNull);
    });

    test('标题完全沾不上就不硬凑', () {
      expect(
        LunabeatFetcher.pickSong(songs, const LyricQuery(title: '七里香')),
        isNull,
      );
      expect(
        LunabeatFetcher.pickSong(songs, const LyricQuery(title: '   ')),
        isNull,
      );
    });
  });

  group('LunabeatFetcher.fetch', () {
    test('按索引挑歌 → 拉 TTML → 拿到逐字时间轴', () async {
      final transport = _FakeTransport(
        index: _index(<Map<String, Object?>>[
          <String, Object?>{
            'title': '晴天',
            'artists': <String>['周杰伦'],
            'path': 'lyrics/aa/1.ttml',
          },
        ]),
        files: <String, String>{'/ttml-hub/lyrics/aa/1.ttml': _ttml},
      );
      final fetcher = LunabeatFetcher(
        base: Uri.parse('http://example.test/ttml-hub'),
        transport: transport,
      );

      final lrc = await fetcher.fetch(
        const LyricQuery(title: '晴天', artist: '周杰伦'),
      );
      expect(lrc, isNotNull);
      expect(lrc!.hasWords, isTrue);
      expect(lrc.lines.map((l) => l.text).toList(), <String>['逐字', '第二']);
      expect(fetcher.name, 'lunabeat');
      expect(transport.hits, <String>[
        '/ttml-hub/api/v1/songs.json',
        '/ttml-hub/lyrics/aa/1.ttml',
      ]);
    });

    test('索引只拉一次，第二首歌复用缓存', () async {
      final transport = _FakeTransport(
        index: _index(<Map<String, Object?>>[
          <String, Object?>{
            'title': '晴天',
            'artists': <String>['周杰伦'],
            'path': 'lyrics/aa/1.ttml',
          },
        ]),
        files: <String, String>{'/ttml-hub/lyrics/aa/1.ttml': _ttml},
      );
      final fetcher = LunabeatFetcher(
        base: Uri.parse('http://example.test/ttml-hub'),
        transport: transport,
      );
      await fetcher.fetch(const LyricQuery(title: '晴天'));
      await fetcher.fetch(const LyricQuery(title: '晴天', artist: '周杰伦'));
      expect(transport.hits.where((p) => p.endsWith('/songs.json')).length, 1);
    });

    test('索引里没有这首歌 / 网络挂了：返回 null，交给下一家', () async {
      final empty = _FakeTransport(
        index: _index(<Map<String, Object?>>[]),
        files: const <String, String>{},
      );
      final f1 = LunabeatFetcher(
        base: Uri.parse('http://example.test/ttml-hub'),
        transport: empty,
      );
      expect(await f1.fetch(const LyricQuery(title: '晴天')), isNull);

      final f2 = LunabeatFetcher(
        base: Uri.parse('http://example.test/ttml-hub'),
        transport: empty,
      );
      expect(await f2.fetch(const LyricQuery(title: '不存在')), isNull);
    });
  });
}
