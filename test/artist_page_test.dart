import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/artist_detail.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/artist_page.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/ios/nav.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _row = MusicSearchRow(
  kind: MusicSearchKind.artist,
  source: MusicSearchSource.netease,
  id: '6452',
  title: '周杰伦',
);

const _detail = ArtistDetail(
  profile: ArtistProfile(
    id: '6452',
    source: MusicSearchSource.netease,
    name: '周杰伦',
    aliases: 'Jay Chou / 周董',
    cover: '',
    desc: '',
    songCount: 591,
    albumCount: 48,
  ),
  albums: <ArtistAlbum>[
    ArtistAlbum(
      id: 11,
      name: '太阳之子',
      cover: '',
      trackCount: 13,
      date: '2026.03.26',
    ),
  ],
  songs: <MusicSong>[
    MusicSong(id: 1, name: '屋顶', artist: '温岚、周杰伦', album: '组曲', seconds: 319),
    MusicSong(
      id: 2,
      name: '布拉格广场',
      artist: '蔡依林、周杰伦',
      album: '看我72变',
      seconds: 294,
    ),
  ],
);

class _Fixed extends ArtistDetailService {
  _Fixed(this.detail, {this.moreSongs, this.extraAlbums});
  final ArtistDetail detail;
  final List<MusicSong>? moreSongs;
  final List<ArtistAlbum>? extraAlbums;

  @override
  Future<ArtistDetail> load(MusicSearchRow row) async => detail;

  @override
  Future<List<MusicSong>> more(
    ArtistProfile profile, {
    required int offset,
  }) async {
    return moreSongs ?? const <MusicSong>[];
  }

  /// 只在第一次续接（offset == 首屏张数）时给一页，之后回空表收尾 —— 与真实
  /// 分页「某页不满就停」的行为一致，也避免测试里去打网络。
  @override
  Future<List<ArtistAlbum>> moreAlbums(
    ArtistProfile profile, {
    required int offset,
  }) async {
    if (offset != detail.albums.length) return const <ArtistAlbum>[];
    return extraAlbums ?? const <ArtistAlbum>[];
  }
}

Widget _host({
  required AppState state,
  required List<MusicPlaylist> opened,
  required List<String> played,
  ArtistDetail detail = _detail,
  List<MusicSong>? moreSongs,
  List<ArtistAlbum>? extraAlbums,
  MusicSearchRow row = _row,
}) {
  return MaterialApp(
    home: ArtistPage(
      row: row,
      state: state,
      onOpenBook: (id) async => played.add(id),
      onOpenPlaylist: opened.add,
      onClose: () {},
      service: _Fixed(detail, moreSongs: moreSongs, extraAlbums: extraAlbums),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('头像、名字、档案行、专辑条与曲目都照数据渲染', (tester) async {
    // 大图吃掉半屏，矮窗口里「全部歌曲」那一行还在缓存区外，给它一块手机高的画布。
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final state = AppState();
    await tester.pumpWidget(_host(state: state, opened: [], played: []));
    await tester.pump();

    // iOS 26 静止态只保留身份区一处名字；顶栏标题滚过头图后才挂载。
    expect(find.text('周杰伦'), findsOneWidget);
    expect(find.byKey(const ValueKey('artist-topbar-title')), findsNothing);
    expect(find.text('Jay Chou / 周董 · 网易云 · 591 首歌曲 · 48 张专辑'), findsOneWidget);
    expect(find.text('专辑'), findsOneWidget);
    expect(find.text('太阳之子'), findsOneWidget);
    expect(find.text('热门歌曲'), findsOneWidget);
    expect(find.text('屋顶'), findsOneWidget);
    expect(find.text('布拉格广场'), findsOneWidget);
  });

  testWidgets('首屏之后的专辑自动续接，不再停在 12 张', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final state = AppState();
    await tester.pumpWidget(
      _host(
        state: state,
        opened: [],
        played: [],
        extraAlbums: const <ArtistAlbum>[
          ArtistAlbum(
            id: 22,
            name: '叶惠美',
            cover: '',
            trackCount: 11,
            date: '2003.07.31',
          ),
        ],
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.text('叶惠美'), findsOneWidget);
  });

  testWidgets('点播放：整张曲目入队，再把当前曲交给主壳', (tester) async {
    final state = AppState();
    final played = <String>[];
    await tester.pumpWidget(_host(state: state, opened: [], played: played));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('artist-play')));
    await tester.pump();
    await tester.pump();

    expect(played.length, 1);
    expect(state.queue.length, 2);
    expect(state.queue.current!.bookId, played.single);
  });

  testWidgets('点随机播放：整张曲目入队并把队列切成随机顺序', (tester) async {
    final state = AppState();
    final played = <String>[];
    await tester.pumpWidget(_host(state: state, opened: [], played: played));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('artist-shuffle')));
    await tester.pump();
    await tester.pump();

    expect(played.length, 1);
    expect(state.queue.length, 2);
    expect(state.queue.shuffle, isTrue);
    expect(state.queue.current!.bookId, played.single);
  });

  testWidgets('点专辑卡：把 album 形态的歌单交给主壳去开', (tester) async {
    // 大图 + 名字块 + 按钮之后才轮到专辑条：矮窗口里它落在缓存区外，
    // 给它一块手机高的画布再点。
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final state = AppState();
    final opened = <MusicPlaylist>[];
    await tester.pumpWidget(_host(state: state, opened: opened, played: []));
    await tester.pump();

    await tester.tap(find.text('太阳之子'));
    await tester.pump();

    expect(opened.length, 1);
    expect(opened.single.kind, 'album');
    expect(opened.single.id, 11);
    expect(opened.single.name, '太阳之子');
  });

  testWidgets('点加载更多：下一段接到尾巴上，新增曲目照常渲染', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final state = AppState();
    await tester.pumpWidget(
      _host(
        state: state,
        opened: [],
        played: [],
        moreSongs: const <MusicSong>[
          MusicSong(
            id: 3,
            name: '晴天',
            artist: '周杰伦',
            album: '叶惠美',
            seconds: 269,
          ),
          MusicSong(
            id: 4,
            name: '以父之名',
            artist: '周杰伦',
            album: '叶惠美',
            seconds: 342,
          ),
        ],
      ),
    );
    await tester.pump();

    expect(find.text('加载更多'), findsOneWidget);
    await tester.tap(find.text('加载更多'));
    await tester.pump();
    await tester.pump();

    expect(find.text('热门歌曲'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('以父之名'), findsOneWidget);
  });

  testWidgets('收藏歌手：点亮并落到 library.v1', (tester) async {
    final state = AppState();
    await tester.pumpWidget(_host(state: state, opened: [], played: []));
    await tester.pump();

    expect(find.byIcon(AppIcons.heartOutline), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('artist-favorite')));
    await tester.pump();
    await tester.pump();

    expect(find.byIcon(AppIcons.heartFilled), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList('library.v1');
    expect(raw, isNotNull);
    final map = jsonDecode(raw!.single) as Map<String, dynamic>;
    expect(map['kind'], 'artist');
    expect(map['source'], 'wy');
    expect(map['id'], '6452');
    expect(map['name'], '周杰伦');
  });

  group('大图地址：按各家图床的尺寸口子要到 1024', () {
    test('网易云：有 param 就改写，没 param 就补上', () {
      expect(
        artistArtworkUrl('http://p1.music.126.net/abc.jpg?param=200y200'),
        'http://p1.music.126.net/abc.jpg?param=1024y1024',
      );
      expect(
        artistArtworkUrl('http://p1.music.126.net/abc.jpg'),
        'http://p1.music.126.net/abc.jpg?param=1024y1024',
      );
    });

    test('酷狗：路径里的 {size} 段换成 1024', () {
      expect(
        artistArtworkUrl(
          'http://imge.kugou.com/stdmusic/{size}/20260101/a.jpg',
        ),
        'http://imge.kugou.com/stdmusic/1024/20260101/a.jpg',
      );
    });

    test('酷狗：softhead/480 段换成 1024', () {
      expect(
        artistArtworkUrl(
          'http://singerimg.kugou.com/uploadpic/softhead/480/abc.jpg',
        ),
        'http://singerimg.kugou.com/uploadpic/softhead/1024/abc.jpg',
      );
    });

    test('QQ：T001R300x300 / T001R150x150 升到 800x800', () {
      expect(
        artistArtworkUrl(
          'https://y.gtimg.cn/music/photo_new/T001R300x300M000abc.jpg',
        ),
        'https://y.gtimg.cn/music/photo_new/T001R800x800M000abc.jpg',
      );
    });

    test('酷我：starheads/120 / starheads/240 升到 1000 并安全化', () {
      expect(
        artistArtworkUrl('http://img2.kuwo.cn/star/starheads/120/abc.jpg'),
        'https://img2.kuwo.cn/star/starheads/1000/abc.jpg',
      );
    });

    test('未知域名与空串原样返回', () {
      const other = 'https://example.com/pic.jpg';
      expect(artistArtworkUrl(other), other);
      expect(artistArtworkUrl(''), '');
    });
  });

  // ---------------------------------------------------------------------------
  // Apple Music 对齐 / 回归
  // ---------------------------------------------------------------------------

  group('Apple Music 对齐与边界回归', () {
    testWidgets('酷狗兜底的歌手：点专辑用酷狗平台打开，不误用行上的网易云', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const neteaseRow = MusicSearchRow(
        kind: MusicSearchKind.artist,
        source: MusicSearchSource.netease,
        id: 'album:123',
        title: '合成歌手',
      );
      final fallbackDetail = ArtistDetail(
        profile: ArtistProfile(
          id: '123',
          source: MusicSearchSource.kugou,
          name: '合成歌手',
        ),
        albums: const <ArtistAlbum>[
          ArtistAlbum(id: 77, name: '兜底专辑', cover: '', trackCount: 8),
        ],
        songs: const <MusicSong>[
          MusicSong(id: 1, name: '歌一', artist: '合成歌手', seconds: 200),
        ],
      );
      final opened = <MusicPlaylist>[];
      await tester.pumpWidget(
        _host(
          state: AppState(),
          opened: opened,
          played: [],
          row: neteaseRow,
          detail: fallbackDetail,
        ),
      );
      await tester.pump();
      await tester.pump();

      await tester.tap(find.text('兜底专辑'));
      await tester.pump();

      expect(opened, hasLength(1));
      expect(opened.single.source, MusicPlatform.kugou);
      expect(opened.single.kind, 'album');
      expect(opened.single.id, 77);
    });

    testWidgets('多专辑歌手：最新发布在热门歌曲之前，专辑横排在热门歌曲之后', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final multiAlbumDetail = ArtistDetail(
        profile: ArtistProfile(
          id: '6452',
          source: MusicSearchSource.netease,
          name: '周杰伦',
          songCount: 2,
          albumCount: 3,
        ),
        albums: const <ArtistAlbum>[
          ArtistAlbum(
            id: 11,
            name: '最伟大的作品',
            cover: '',
            trackCount: 12,
            date: '2022.07.15',
          ),
          ArtistAlbum(
            id: 12,
            name: '叶惠美',
            cover: '',
            trackCount: 11,
            date: '2003.07.31',
          ),
          ArtistAlbum(
            id: 13,
            name: '范特西',
            cover: '',
            trackCount: 10,
            date: '2001.09.14',
          ),
        ],
        songs: const <MusicSong>[
          MusicSong(id: 1, name: '屋顶', artist: '周杰伦', seconds: 319),
          MusicSong(id: 2, name: '晴天', artist: '周杰伦', seconds: 269),
        ],
      );
      await tester.pumpWidget(
        _host(
          state: AppState(),
          opened: [],
          played: [],
          detail: multiAlbumDetail,
        ),
      );
      await tester.pump();
      await tester.pump();

      // 用渲染位置断言顺序：最新发布在热门歌曲之上，专辑横排在热门歌曲之下。
      final latestFinder = find.text('最新发布');
      final songsFinder = find.text('热门歌曲');
      expect(latestFinder, findsOneWidget);
      expect(songsFinder, findsOneWidget);
      final latestY = tester.getTopLeft(latestFinder).dy;
      final songsY = tester.getTopLeft(songsFinder).dy;
      expect(latestY, lessThan(songsY));
      // 「专辑」段落在热门歌曲行之后（独立 SliverToBoxAdapter）。
      expect(find.text('专辑'), findsOneWidget);
      expect(find.text('叶惠美'), findsOneWidget);
      expect(find.text('范特西'), findsOneWidget);
    });

    testWidgets('顶栏三键统一使用 IosGlassPillButton 液态玻璃材质', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _host(state: AppState(), opened: [], played: []),
      );
      await tester.pump();
      await tester.pump();

      for (final key in <String>['artist-back', 'artist-favorite', 'artist-more']) {
        final finder = find.byKey(ValueKey(key));
        expect(finder, findsOneWidget);
        expect(find.ancestor(
          of: finder,
          matching: find.byType(IosGlassPillButton),
        ), findsOneWidget);
      }
    });

    testWidgets('滚过头图后顶栏标题严格水平居中', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _host(state: AppState(), opened: [], played: []),
      );
      await tester.pump();
      await tester.pump();

      await tester.drag(
        find.byType(CustomScrollView),
        const Offset(0, -700),
      );
      await tester.pump(const Duration(milliseconds: 100));

      final title = find.byKey(const ValueKey('artist-topbar-title'));
      expect(title, findsOneWidget);
      final titleCenter = tester.getCenter(title).dx;
      final pageCenter = tester.getSize(find.byType(MaterialApp)).width / 2;
      expect((titleCenter - pageCenter).abs(), lessThanOrEqualTo(2.0));
    });

    testWidgets('相似艺人用 88×88 圆形 CoverArt 头像', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final detailWithSimilar = ArtistDetail(
        profile: ArtistProfile(
          id: '6452',
          source: MusicSearchSource.netease,
          name: '周杰伦',
        ),
        songs: const <MusicSong>[
          MusicSong(id: 1, name: '屋顶', artist: '周杰伦', seconds: 319),
        ],
        similarArtists: const <SimilarArtist>[
          SimilarArtist(
            id: '6453',
            name: '林俊杰',
            source: 'wy',
            cover: 'https://example.com/avatar.jpg',
          ),
        ],
      );
      await tester.pumpWidget(
        _host(
          state: AppState(),
          opened: [],
          played: [],
          detail: detailWithSimilar,
        ),
      );
      await tester.pump();
      await tester.pump();

      final similarSection = find.byKey(
        const ValueKey<String>('artist-similar-section'),
      );
      await tester.ensureVisible(similarSection);
      await tester.pump();

      final covers = tester.widgetList<CoverArt>(
        find.descendant(of: similarSection, matching: find.byType(CoverArt)),
      );
      expect(covers, isNotEmpty);
      expect(covers.first.size, 88);
      expect(covers.first.radius, 44);
      expect(find.text('相似艺人'), findsOneWidget);
    });

    testWidgets('两首 id==0 的歌用不同 rid 渲染，不抛重复 key 异常', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final zeroIdDetail = ArtistDetail(
        profile: ArtistProfile(
          id: '6452',
          source: MusicSearchSource.netease,
          name: '周杰伦',
          songCount: 2,
        ),
        songs: const <MusicSong>[
          MusicSong(
            id: 0,
            name: '同名录音A',
            artist: '周杰伦',
            seconds: 200,
            rid: 'wy:zero-a',
          ),
          MusicSong(
            id: 0,
            name: '同名录音B',
            artist: '周杰伦',
            seconds: 220,
            rid: 'wy:zero-b',
          ),
        ],
      );
      await tester.pumpWidget(
        _host(
          state: AppState(),
          opened: [],
          played: [],
          detail: zeroIdDetail,
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('artist-swipe-row-wy:zero-a')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('artist-swipe-row-wy:zero-b')),
        findsOneWidget,
      );
      expect(find.text('同名录音A'), findsOneWidget);
      expect(find.text('同名录音B'), findsOneWidget);
    });
  });
}
