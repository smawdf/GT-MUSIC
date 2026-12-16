import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_feed.dart' as feed;
import 'package:gt_listen/music_netease.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_search.dart';
import 'package:gt_listen/music_search_ranker.dart';
import 'package:gt_listen/music_search_rows.dart';

MusicSearchRow row(
  String title, {
  String artist = '周杰伦',
  MusicSearchSource source = MusicSearchSource.qq,
  String quality = '',
  String cover = '',
  String versionNote = '',
  String album = '叶惠美',
  int? popularity,
  bool? isOriginal,
  int? platformRank,
}) {
  final song = feed.MusicSong(
    id: title.hashCode,
    name: title,
    artist: artist,
    album: album,
    seconds: 200,
    source: source.platform ?? MusicPlatform.netease,
  );
  return MusicSearchRow(
    kind: MusicSearchKind.song,
    source: source,
    id: title,
    title: title,
    subtitle: artist,
    cover: cover,
    quality: quality,
    song: song,
    versionNote: versionNote,
    popularity: popularity,
    isOriginal: isOriginal,
    platformRank: platformRank,
  );
}

void main() {
  group('ranker', () {
    test('official studio original beats cover/DJ/remix/accompaniment/0.8x/live even with 母带 and earlier position', () {
      final original = row('晴天', quality: '128K');
      final rows = <MusicSearchRow>[
        row('晴天 (DJ版)', quality: '母带'),
        row('晴天 (cover)', quality: '母带'),
        row('晴天 (Remix)', quality: '母带'),
        row('晴天 (伴奏)', quality: '母带'),
        row('晴天 (0.8x)', quality: '母带'),
        row('晴天 (Live)', quality: '母带'),
        original,
      ];
      expect(
        rankSongSearchRows(rows, '晴天').first.title,
        '晴天',
        reason: '原唱压住各种衍生版本',
      );
      expect(pickBestSongSearchRow(rows, '晴天')?.title, '晴天');
    });

    test('NetEase originCoverType 2 (cover) penalized, originCoverType 1 with high pop wins', () {
      final cover = row(
        '晴天 (翻唱)',
        source: MusicSearchSource.netease,
        quality: '母带',
        isOriginal: false,
        popularity: 99,
        platformRank: 0,
      );
      final original = row(
        '晴天',
        source: MusicSearchSource.qq,
        isOriginal: true,
        popularity: 100,
        platformRank: 1,
      );
      expect(pickBestSongSearchRow([cover, original], '晴天')?.title, '晴天');
    });

    test('platform rank and popularity beat obscure high-bitrate track', () {
      final hot = row(
        '晴天',
        popularity: 100,
        platformRank: 0,
        quality: '320K',
      );
      final obscure = row(
        '晴天',
        popularity: 5,
        platformRank: 12,
        quality: '母带',
      );
      expect(pickBestSongSearchRow([obscure, hot], '晴天'), same(hot));
    });

    test('cross-platform consensus original beats single-platform cover', () {
      final originals = <MusicSearchRow>[
        row('晴天', source: MusicSearchSource.qq, platformRank: 0),
        row('晴天', source: MusicSearchSource.netease, platformRank: 0),
        row('晴天', source: MusicSearchSource.kugou, platformRank: 0),
      ];
      final cover = row(
        '晴天 (翻唱)',
        source: MusicSearchSource.kuwo,
        quality: '母带',
        isOriginal: false,
        platformRank: 0,
      );
      expect(
        pickBestSongSearchRow([cover, ...originals], '晴天')?.source,
        isIn(<MusicSearchSource>[
          MusicSearchSource.qq,
          MusicSearchSource.netease,
          MusicSearchSource.kugou,
        ]),
      );
    });

    test('multi-token query both orders picks exact original', () {
      final rows = <MusicSearchRow>[
        row('晴天 (现场)', artist: '周杰伦'),
        row('晴天', artist: '周杰伦', isOriginal: true),
      ];
      expect(pickBestSongSearchRow(rows, '周杰伦 晴天')?.title, '晴天');
      expect(pickBestSongSearchRow(rows, '晴天 周杰伦')?.title, '晴天');
    });

    test('explicit user intent (Live / 伴奏 / DJ) is not penalized', () {
      for (final q in <String>['晴天 Live', '晴天 伴奏', '晴天 DJ']) {
        final live = row('晴天', versionNote: q.split(' ').last, quality: '320K');
        final studio = row('晴天', isOriginal: true, quality: '128K');
        final picked = pickBestSongSearchRow([studio, live], q);
        expect(picked, isNotNull, reason: '$q 必须有结果');
        expect(
          picked!.versionNote,
          q.split(' ').last,
          reason: '用户主动要求 $q，不应被当衍生版本打入冷宫',
        );
      }
    });

    test('guards: empty query / fewer than 2 songs return null', () {
      expect(pickBestSongSearchRow(const <MusicSearchRow>[], '晴天'), isNull);
      expect(pickBestSongSearchRow([row('晴天')], '晴天'), isNull);
      expect(pickBestSongSearchRow([row('晴天'), row('夜曲')], '  '), isNull);
      final nonSongs = <MusicSearchRow>[
        const MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.qq,
          id: '1',
          title: '周杰伦',
        ),
        const MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.netease,
          id: '2',
          title: '林俊杰',
        ),
      ];
      expect(pickBestSongSearchRow(nonSongs, '周杰伦'), isNull);
    });

    test('stripTitleSuffix / canonicalSongKey', () {
      expect(stripTitleSuffix('孤勇者 (《英雄联盟》主题曲)'), '孤勇者');
      expect(stripTitleSuffix('稻香（Live）'), '稻香');
      expect(
        canonicalSongKey(row('晴天 (Live)', artist: '周杰伦')),
        '晴天|周杰伦',
      );
    });

    test('preferred platform wins among equal originals (both directions)', () {
      final qq = row(
        '晴天',
        source: MusicSearchSource.qq,
        platformRank: 0,
      );
      final netease = row(
        '晴天',
        source: MusicSearchSource.netease,
        popularity: 100,
        isOriginal: true,
        platformRank: 0,
      );
      // QQ 排第一，尽管没有热度/原唱字段，也应压过带 +110 的网易云。
      expect(
        pickBestSongSearchRow(
          [netease, qq],
          '晴天',
          preferredSources: const <MusicSearchSource>[
            MusicSearchSource.qq,
            MusicSearchSource.netease,
            MusicSearchSource.kuwo,
          ],
        ),
        same(qq),
      );
      // 反过来网易云排第一时，网易云胜出。
      expect(
        pickBestSongSearchRow(
          [qq, netease],
          '晴天',
          preferredSources: const <MusicSearchSource>[
            MusicSearchSource.netease,
            MusicSearchSource.qq,
          ],
        ),
        same(netease),
      );
    });

    test('preferred platform must not let a cover/DJ beat a studio original', () {
      final cover = row(
        '晴天 (翻唱)',
        source: MusicSearchSource.qq,
        quality: '母带',
        popularity: 100,
        isOriginal: false,
        platformRank: 0,
      );
      final original = row(
        '晴天',
        source: MusicSearchSource.netease,
        isOriginal: true,
        platformRank: 0,
      );
      expect(
        pickBestSongSearchRow(
          [cover, original],
          '晴天',
          preferredSources: const <MusicSearchSource>[
            MusicSearchSource.qq,
            MusicSearchSource.netease,
          ],
        ),
        same(original),
      );
    });

    test('preferred platform must not let an obscure track beat a hot original', () {
      final obscure = row(
        '晴天',
        source: MusicSearchSource.qq,
        popularity: 5,
        platformRank: 10,
      );
      final hot = row(
        '晴天',
        source: MusicSearchSource.netease,
        popularity: 100,
        platformRank: 0,
        isOriginal: true,
      );
      expect(
        pickBestSongSearchRow(
          [obscure, hot],
          '晴天',
          preferredSources: const <MusicSearchSource>[
            MusicSearchSource.qq,
            MusicSearchSource.netease,
          ],
        ),
        same(hot),
      );
    });

    test('no double penalty stacking for isOriginal:false + 翻唱 title', () {
      final cover = row('晴天 (翻唱)', isOriginal: false);
      // Same text-relevance tier (core title == query), no derivative terms.
      final studio = row('晴天 (Album Version)');
      final coverScore = scoreSongSearchRow(cover, '晴天');
      final studioScore = scoreSongSearchRow(studio, '晴天');
      // 重罚只计一次 -480（若叠加 -420 则为 -900）。
      expect(studioScore - coverScore, closeTo(480, 0.001));
      expect(studioScore - coverScore, lessThan(500));
    });

    test('centered popularity: 50 == null, 100 > null > 10', () {
      final neutral = scoreSongSearchRow(row('晴天', popularity: 50), '晴天');
      final missing = scoreSongSearchRow(row('晴天'), '晴天');
      final hot = scoreSongSearchRow(row('晴天', popularity: 100), '晴天');
      final cold = scoreSongSearchRow(row('晴天', popularity: 10), '晴天');
      expect(neutral, closeTo(missing, 0.001));
      expect(hot, greaterThan(missing));
      expect(missing, greaterThan(cold));
    });
  });

  group('parsers', () {
    test('NetEase pop / originCoverType / alia+tns parsed', () {
      final song = NeteaseClient.parseSong(<String, dynamic>{
        'id': 1,
        'name': '晴天',
        'artists': <Map<String, dynamic>>[<String, dynamic>{'name': '周杰伦'}],
        'album': <String, dynamic>{'name': '叶惠美'},
        'duration': 269000,
        'pop': 98,
        'originCoverType': 1,
        'alia': <String>['晴天 (原唱)'],
        'tns': <String>['Sunny Day'],
      })!;
      expect(song.popularity, 98);
      expect(song.originCoverType, 1);
      expect(song.versionNote, contains('Sunny Day'));
      expect(song.versionNote, contains('晴天 (原唱)'));
    });

    test('Kuwo SCORE100 / SUBTITLE parsed', () {
      const body = '{"abslist":[{"NAME":"晴天","ARTIST":"周杰伦",'
          '"DC_TARGETID":"123","SCORE100":"88","SUBTITLE":"(Live)"}]}';
      final rows = parseKuwoSongs(body);
      expect(rows.single.popularity, 88);
      expect(rows.single.versionNote, '(Live)');
    });

    test('Kugou Original / Auxiliary parsed', () {
      const body = '{"data":{"info":[{"hash":"abc","songname":"晴天",'
          '"singername":"周杰伦","Original":1,'
          '"OtherName":"晴天","Auxiliary":"(DJ版)"}]}}';
      final hits = parseKugouSongHits(body);
      expect(hits.single.isOriginal, isTrue);
      expect(hits.single.versionNote, contains('(DJ版)'));
      expect(hits.single.versionNote, contains('晴天'));
    });

    test('QQ subtitle parsed into versionNote', () {
      const body = '{"data":{"song":{"list":[{"songmid":"m1",'
          '"songname":"晴天","singer":[{"name":"周杰伦"}],'
          '"subtitle":"(Live)"}]}}}';
      final hits = parseQqSongHits(body);
      expect(hits.single.versionNote, '(Live)');
    });
  });
}
