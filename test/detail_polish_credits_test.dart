import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/album_detail.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/artist_detail.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/song_credits.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/album_page.dart';
import 'package:gt_listen/ui/artist_page.dart';
import 'package:gt_listen/ui/credits_sheet.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:gt_listen/ui/playlist_filter_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(900, 2000);
    view.devicePixelRatio = 1.0;
    addTearDown(view.reset);
  });

  group('SongCredits.fromLines', () {
    test('网易云 / QQ 歌词头：多作者拆分与去重、规范中文角色名', () {
      final lines = <LyricLine>[
        LyricLine(at: Duration.zero, text: '[00:00.00] 作词 : 方文山 / 林夕'),
        const LyricLine(at: Duration.zero, text: '作曲：周杰伦 / 林夕'),
        const LyricLine(at: Duration.zero, text: '编曲：洪敬尧 / 林夕'),
        const LyricLine(at: Duration.zero, text: 'Lyrics by: Vincent Fang'),
        const LyricLine(at: Duration.zero, text: 'Composer: Jay Chou'),
        const LyricLine(at: Duration.zero, text: 'Producer: 周杰伦 / 林夕'),
        const LyricLine(at: Duration.zero, text: '混音：目前听得见'),
        const LyricLine(at: Duration.zero, text: '母带：Sterling Sound'),
        const LyricLine(at: Duration.zero, text: '吉他：蔡科俊'),
        const LyricLine(at: Duration.zero, text: '钢琴：洪敬尧'),
        const LyricLine(at: Duration.zero, text: '监制：杨瑞代'),
        const LyricLine(at: Duration.zero, text: '出品：杰威尔音乐'),
        const LyricLine(at: Duration.zero, text: '词：林夕'),
        const LyricLine(at: Duration.zero, text: '曲：周杰伦'),
        // 第 21 行起不参与解析。
        ...List<LyricLine>.generate(
          12,
          (i) => LyricLine(at: Duration.zero, text: '第${20 + i}行'),
        ),
        const LyricLine(at: Duration.zero, text: '作词：不该被读到'),
      ];

      final credits = SongCredits.fromLines(
        lines: lines,
        title: '晴天',
        artist: '周杰伦',
        album: '叶惠美',
        cover: '',
        sourceLabel: '网易云音乐',
        qualityLabel: '无损',
        durationSec: 269,
      );

      expect(credits.hasProduction, isTrue);
      expect(credits.title, '晴天');
      expect(credits.production.map((e) => e.role), <String>[
        '作词',
        '作曲',
        '编曲',
        '制作人',
        '混音',
        '母带',
        '吉他',
        '钢琴',
        '监制',
        '出品',
      ]);
      final byRole = {
        for (final entry in credits.production) entry.role: entry.names,
      };
      expect(byRole['作词'], <String>['方文山', '林夕', 'Vincent Fang']);
      expect(byRole['作曲'], <String>['周杰伦', '林夕', 'Jay Chou']);
      expect(byRole['编曲'], <String>['洪敬尧', '林夕']);
      expect(byRole['制作人'], <String>['周杰伦', '林夕']);
      expect(byRole['出品'], <String>['杰威尔音乐']);
    });

    test('歌词里没有制作信息时 production 为空，hasProduction 为 false', () {
      final credits = SongCredits.fromLines(
        lines: const [
          LyricLine(at: Duration.zero, text: '故事的小黄花'),
          LyricLine(at: Duration.zero, text: '从出生那年就飘着'),
        ],
        title: '晴天',
        artist: '周杰伦',
      );
      expect(credits.production, isEmpty);
      expect(credits.hasProduction, isFalse);
    });
  });

  testWidgets('showSongCreditsSheet 渲染三组信息', (tester) async {
    final credits = SongCredits.fromLines(
      lines: const [
        LyricLine(at: Duration.zero, text: '作词：方文山'),
        LyricLine(at: Duration.zero, text: '作曲：周杰伦'),
      ],
      title: '晴天',
      artist: '周杰伦',
      album: '叶惠美',
      sourceLabel: '网易云音乐',
      qualityLabel: '无损',
      durationSec: 269,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showSongCreditsSheet(
                  context: ctx,
                  credits: credits,
                  dark: true,
                ),
                child: const Text('打开制作人员'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开制作人员'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('制作人员'), findsOneWidget);
    expect(find.text('表演者'), findsOneWidget);
    expect(find.text('创作与制作'), findsOneWidget);
    expect(find.text('音频与来源'), findsOneWidget);
    expect(find.text('方文山'), findsOneWidget);
    expect(find.text('叶惠美'), findsOneWidget);
    expect(find.text('网易云音乐'), findsOneWidget);
    expect(find.text('4:29'), findsOneWidget);
  });

  group('歌单内查找与排序', () {
    const songs = <MusicSong>[
      MusicSong(id: 1, name: '稻香', artist: '周杰伦', seconds: 223),
      MusicSong(id: 2, name: '晴天', artist: '林俊杰', seconds: 269),
      MusicSong(id: 3, name: '夜曲', artist: '周杰伦', seconds: 205),
    ];

    test('visibleSongs：拼音 / 歌手过滤与稳定排序', () {
      expect(
        visibleSongs(songs, 'qing', PlaylistSortMode.defaultOrder).single.name,
        '晴天',
      );
      expect(
        visibleSongs(songs, '周杰伦', PlaylistSortMode.defaultOrder).map((s) => s.id),
        <int>[1, 3],
      );
      final byDuration = visibleSongs(songs, '', PlaylistSortMode.duration);
      expect(byDuration.map((s) => s.id), <int>[3, 1, 2]);
      final byTitle = visibleSongs(songs, '', PlaylistSortMode.title);
      expect(byTitle.map((s) => s.name), <String>['稻香', '晴天', '夜曲']);
    });

    testWidgets('MusicPlaylistPage：查找框 + 排序按钮可见，拼音过滤生效', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ModeScope(
            controller: ModeController(),
            child: MusicPlaylistPage(
              playlist: const MusicPlaylist(id: 7, name: '测试歌单', trackCount: 3),
              state: AppState(),
              onOpenBook: (_) async {},
              onClose: () {},
              fetcher: (_) async => songs,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const ValueKey('playlist-search-input')), findsOneWidget);
      expect(find.byKey(const ValueKey('playlist-sort-btn')), findsOneWidget);
      expect(find.text('稻香'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('playlist-search-input')),
        'qing',
      );
      await tester.pump();
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('稻香'), findsNothing);

      // 无命中时给一句人话 + 清空按钮。
      await tester.enterText(
        find.byKey(const ValueKey('playlist-search-input')),
        '不存在',
      );
      await tester.pump();
      expect(find.text('歌单内没有匹配的歌曲'), findsOneWidget);
      await tester.tap(find.text('清空筛选'));
      await tester.pump();
      expect(find.text('稻香'), findsOneWidget);
    });
  });

  group('专辑底注', () {
    test('formatAlbumDuration：秒 / 分钟 / 小时分钟 / 无数据', () {
      expect(formatAlbumDuration(0), '');
      expect(formatAlbumDuration(45), '45 秒');
      expect(formatAlbumDuration(46 * 60), '46 分钟');
      expect(formatAlbumDuration(72 * 60), '1 小时 12 分钟');
      expect(formatAlbumDuration(3600), '1 小时');
    });

    testWidgets('AlbumPage 尾部渲染「N 首歌曲、XX 分钟」与来源', (tester) async {
      final detail = AlbumDetail(
        profile: AlbumProfile(
          id: '9',
          source: MusicPlatform.netease,
          name: '新专辑',
          artist: '周杰伦',
          cover: '',
          date: '2020.01.01',
          trackCount: 2,
        ),
        songs: const <MusicSong>[
          MusicSong(id: 1, name: '甲', artist: '周杰伦', seconds: 600),
          MusicSong(id: 2, name: '乙', artist: '周杰伦', seconds: 600),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AlbumPage(
            playlist: const MusicPlaylist(
              id: 9,
              name: '新专辑',
              source: MusicPlatform.netease,
              kind: 'album',
            ),
            state: AppState(),
            onOpenBook: (_) async {},
            onClose: () {},
            service: _FixedAlbum(detail),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const ValueKey('album-footer-summary')), findsOneWidget);
      expect(find.text('2 首歌曲、20 分钟'), findsOneWidget);
      expect(find.text('2020.01.01'), findsOneWidget);
      expect(find.text('来源 · 网易云'), findsOneWidget);
    });
  });

  group('歌手页最新发布与相似艺人', () {
    test('pickLatestRelease：取日期最大的一张；都没日期就取第一张', () {
      const albums = <ArtistAlbum>[
        ArtistAlbum(id: 1, name: '旧', date: '2020.01.01'),
        ArtistAlbum(id: 2, name: '新', date: '2025.06.01'),
        ArtistAlbum(id: 3, name: '无日期'),
      ];
      expect(pickLatestRelease(albums)?.name, '新');
      expect(pickLatestRelease(const <ArtistAlbum>[]), isNull);
      expect(
        pickLatestRelease(const <ArtistAlbum>[
          ArtistAlbum(id: 4, name: '先'),
          ArtistAlbum(id: 5, name: '后'),
        ])?.name,
        '先',
      );
    });

    testWidgets('渲染最新发布卡与相似艺人圆形横排并响应点击', (tester) async {
      final detail = ArtistDetail(
        profile: ArtistProfile(
          id: '1',
          source: MusicSearchSource.netease,
          name: '周杰伦',
        ),
        albums: const <ArtistAlbum>[
          ArtistAlbum(
            id: 11,
            name: '最伟大的作品',
            cover: '',
            trackCount: 12,
            date: '2022.07.15',
          ),
        ],
        songs: const <MusicSong>[
          MusicSong(id: 1, name: '最伟大的作品', artist: '周杰伦', seconds: 200),
        ],
        similarArtists: const <SimilarArtist>[
          SimilarArtist(
            id: '6452',
            name: '林俊杰',
            cover: '',
            source: 'wy',
          ),
        ],
      );
      final opened = <MusicPlaylist>[];
      final openedArtists = <MusicSearchRow>[];

      await tester.pumpWidget(
        MaterialApp(
          home: ArtistPage(
            row: const MusicSearchRow(
              kind: MusicSearchKind.artist,
              source: MusicSearchSource.netease,
              id: '1',
              title: '周杰伦',
            ),
            state: AppState(),
            onOpenBook: (_) async {},
            onOpenPlaylist: opened.add,
            onClose: () {},
            onOpenArtist: openedArtists.add,
            service: _FixedArtist(detail),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const ValueKey('artist-latest-release')), findsOneWidget);
      expect(find.text('最伟大的作品'), findsWidgets);
      expect(find.text('12 首'), findsWidgets);
      expect(find.byKey(const ValueKey('artist-similar-section')), findsOneWidget);
      expect(find.text('林俊杰'), findsOneWidget);

      // 点最新发布：走打开专辑的链路。
      await tester.tap(find.byKey(const ValueKey('artist-latest-release')));
      await tester.pump();
      expect(opened, hasLength(1));
      expect(opened.single.name, '最伟大的作品');

      // 点相似艺人：把下一位歌手交给宿主。
      await tester.tap(find.text('林俊杰'));
      await tester.pump();
      expect(openedArtists, hasLength(1));
      expect(openedArtists.single.title, '林俊杰');
      expect(openedArtists.single.kind, MusicSearchKind.artist);
    });
  });
}

class _FixedAlbum extends AlbumDetailService {
  _FixedAlbum(this.detail);
  final AlbumDetail detail;

  @override
  Future<AlbumDetail> load(MusicPlaylist playlist, {bool force = false}) async =>
      detail;
}

class _FixedArtist extends ArtistDetailService {
  _FixedArtist(this.detail);
  final ArtistDetail detail;

  @override
  Future<ArtistDetail> load(MusicSearchRow row) async => detail;

  @override
  Future<List<MusicSong>> more(
    ArtistProfile profile, {
    required int offset,
  }) async =>
      const <MusicSong>[];

  @override
  Future<List<ArtistAlbum>> moreAlbums(
    ArtistProfile profile, {
    required int offset,
  }) async =>
      const <ArtistAlbum>[];
}
