/// 歌手页 Stage 2：多音源切换 / 双排序 / 8 首预览 / 全部专辑表 / 懒加载相似艺人。
///
/// 纪律：这一页常驻呼吸动画（封面漂移 + 取色呼吸），一律不用 pumpAndSettle，
/// 只用有界的 pump(Duration)；showToast 有 2100ms 定时器，结尾必须走完。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/artist_detail.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/artist_page.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _row = MusicSearchRow(
  kind: MusicSearchKind.artist,
  source: MusicSearchSource.netease,
  id: '6452',
  title: '周杰伦',
);

const _qqRow = MusicSearchRow(
  kind: MusicSearchKind.artist,
  source: MusicSearchSource.qq,
  id: 'mid001',
  mid: 'mid001',
  title: '林俊杰',
);

MusicSong _song(int i) => MusicSong(
  id: i,
  name: '曲目$i',
  artist: '周杰伦',
  album: '专辑$i',
  seconds: 200 + i,
);

List<MusicSong> _songs(int count) => <MusicSong>[
  for (var i = 1; i <= count; i++) _song(i),
];

const _twoAlbums = <ArtistAlbum>[
  ArtistAlbum(id: 11, name: '叶惠美', date: '2003.07.31', trackCount: 11),
  ArtistAlbum(id: 12, name: '范特西', date: '2001.09.14', trackCount: 10),
];

ArtistDetail _neteaseDetail({
  int songCount = 12,
  List<ArtistAlbum> albums = _twoAlbums,
  List<MusicSong>? songs,
  List<SimilarArtist> similar = const <SimilarArtist>[],
  String desc = '',
}) => ArtistDetail(
  profile: ArtistProfile(
    id: '6452',
    source: MusicSearchSource.netease,
    name: '周杰伦',
    aliases: 'Jay Chou',
    desc: desc,
    songCount: songCount,
    albumCount: albums.length,
  ),
  albums: albums,
  songs: songs ?? _songs(songCount),
  similarArtists: similar,
);

/// 可编排的假取数：首屏、按排序口径的一页、换源、相似艺人各自给答案。
class _FakeArtist extends ArtistDetailService {
  _FakeArtist({
    required this.detail,
    this.latestSongs = const <MusicSong>[],
    this.switched,
    this.similar = const <SimilarArtist>[],
    this.switchFails = false,
    this.latestResult,
    this.refreshFails = false,
  });

  final ArtistDetail detail;
  final List<MusicSong> latestSongs;
  final ArtistDetail? switched;
  final List<SimilarArtist> similar;
  final bool switchFails;
  final Future<List<MusicSong>>? latestResult;
  final bool refreshFails;
  int loads = 0;

  final List<(ArtistSort, int)> sortRequests = <(ArtistSort, int)>[];
  int switchCalls = 0;
  int similarCalls = 0;

  @override
  Future<ArtistDetail> load(MusicSearchRow row) async {
    if (++loads > 1 && refreshFails) throw const ArtistUnavailable();
    return detail;
  }

  @override
  Future<List<MusicSong>> songsBySort(
    ArtistProfile profile, {
    required ArtistSort sort,
    required int offset,
    List<ArtistAlbum> albums = const <ArtistAlbum>[],
  }) async {
    sortRequests.add((sort, offset));
    if (sort == ArtistSort.hot) {
      return const <MusicSong>[];
    }
    if (latestResult != null) return latestResult!;
    return latestSongs;
  }

  @override
  Future<List<ArtistAlbum>> moreAlbums(
    ArtistProfile profile, {
    required int offset,
  }) async => const <ArtistAlbum>[];

  @override
  Future<ArtistDetail> switchSource(
    String artistName,
    MusicSearchSource target,
  ) async {
    switchCalls++;
    if (switchFails) throw const ArtistUnavailable();
    return switched ?? detail;
  }

  @override
  Future<List<SimilarArtist>> loadSimilar(ArtistProfile profile) async {
    similarCalls++;
    return similar;
  }
}

class _PagedArtist extends ArtistDetailService {
  _PagedArtist({
    required this.detail,
    required this.firstPage,
    required this.lastPage,
  });

  final ArtistDetail detail;
  final List<ArtistAlbum> firstPage;
  final Future<List<ArtistAlbum>> lastPage;
  int moreCalls = 0;

  @override
  Future<ArtistDetail> load(MusicSearchRow row) async => detail;

  @override
  Future<List<ArtistAlbum>> moreAlbums(
    ArtistProfile profile, {
    required int offset,
  }) {
    moreCalls++;
    if (offset == 12) return Future<List<ArtistAlbum>>.value(firstPage);
    return lastPage;
  }
}

Widget _host({
  required ArtistDetailService service,
  required AppState state,
  required List<String> played,
  required List<MusicPlaylist> opened,
  MusicSearchRow row = _row,
  Future<void> Function(List<MusicSong> songs)? onDownloadAll,
  void Function(String name)? onSearchArtist,
  void Function(String query)? onSearchSong,
}) => MaterialApp(
  home: ArtistPage(
    row: row,
    state: state,
    onOpenBook: (id) async => played.add(id),
    onOpenPlaylist: opened.add,
    onClose: () {},
    service: service,
    onDownloadAll: onDownloadAll,
    onSearchArtist: onSearchArtist,
    onSearchSong: onSearchSong,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    toastMsg.value = '';
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(800, 2400);
    view.devicePixelRatio = 1.0;
    addTearDown(view.reset);
  });

  /// 两帧让异步 load 落地，再推 60ms 过进场动画的开头。
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
  }

  /// toast 带 2100ms 定时器，菜单还有退场动画，结尾一起消化掉。
  Future<void> drain(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 点一下卡片外的空白把 iOS 上下文菜单关掉（菜单本身不会自己消失）。
  Future<void> dismissMenu(WidgetTester tester) async {
    await tester.tapAt(const Offset(12, 2340));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  // ---------------------------------------------------------------------------
  // A. 曲目双排序
  // ---------------------------------------------------------------------------

  group('曲目排序：热门 ↔ 发布时间', () {
    testWidgets('切到发布时间会打 songsBySort(latest)，再切回热门走缓存不再取数', (tester) async {
      final latest = <MusicSong>[
        const MusicSong(id: 91, name: '最新一首', artist: '周杰伦', seconds: 180),
        const MusicSong(id: 92, name: '次新一首', artist: '周杰伦', seconds: 190),
      ];
      final service = _FakeArtist(
        detail: _neteaseDetail(),
        latestSongs: latest,
      );
      await tester.pumpWidget(
        _host(service: service, state: AppState(), played: [], opened: []),
      );
      await settle(tester);

      expect(
        find.byKey(const ValueKey('artist-song-sort-hot')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('artist-song-sort-latest')),
        findsOneWidget,
      );
      expect(find.text('热门歌曲'), findsOneWidget);
      expect(find.text('曲目1'), findsOneWidget);
      expect(service.sortRequests, isEmpty);

      await tester.tap(find.byKey(const ValueKey('artist-song-sort-latest')));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      expect(service.sortRequests, <(ArtistSort, int)>[(ArtistSort.latest, 0)]);
      expect(find.text('最新歌曲'), findsOneWidget);
      expect(find.text('热门歌曲'), findsNothing);
      expect(find.text('最新一首'), findsOneWidget);
      expect(find.text('曲目1'), findsNothing);

      // 切回热门：已经缓存，不应该再发一次请求。
      await tester.tap(find.byKey(const ValueKey('artist-song-sort-hot')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      expect(service.sortRequests, hasLength(1));
      expect(find.text('热门歌曲'), findsOneWidget);
      expect(find.text('曲目1'), findsOneWidget);
      expect(find.text('最新一首'), findsNothing);
    });

    testWidgets('刷新资料失败保留在途排序，退场时等恢复可见再更新', (tester) async {
      final gate = Completer<List<MusicSong>>();
      final service = _FakeArtist(
        detail: _neteaseDetail(),
        latestResult: gate.future,
        refreshFails: true,
      );
      final page = _host(service: service, state: AppState(), played: [], opened: []);
      Future<void> show(bool enabled) async {
        await tester.pumpWidget(TickerMode(enabled: enabled, child: page));
        await settle(tester);
      }

      await show(true);
      await tester.tap(find.byKey(const ValueKey('artist-song-sort-latest')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('artist-more')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('刷新资料'));
      await drain(tester);
      expect(service.loads, 2);
      expect(find.text('曲目1'), findsOneWidget);
      await show(false);
      gate.complete([_song(91)]);
      await settle(tester);
      expect(find.text('曲目91'), findsNothing);
      await show(true);
      expect(find.text('最新歌曲'), findsOneWidget);
      expect(find.text('曲目91'), findsOneWidget);
      expect(service.sortRequests, [(ArtistSort.latest, 0)]);
      await drain(tester);
    });

    testWidgets('服务端没给时间排序时按专辑日期兜底，页面不会空白', (tester) async {
      final albums = <ArtistAlbum>[
        const ArtistAlbum(
          id: 12,
          name: '专辑2',
          date: '2001.09.14',
          trackCount: 10,
        ),
        const ArtistAlbum(
          id: 11,
          name: '专辑1',
          date: '2003.07.31',
          trackCount: 11,
        ),
      ];
      final service = _FakeArtist(
        detail: _neteaseDetail(albums: albums, songs: _songs(3)),
      );
      await tester.pumpWidget(
        _host(service: service, state: AppState(), played: [], opened: []),
      );
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('artist-song-sort-latest')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      expect(find.text('最新歌曲'), findsOneWidget);
      // 兜底：曲目3（专辑3）没有日期排最后，曲目1/2 按专辑日期 2003 > 2001。
      expect(find.text('曲目1'), findsOneWidget);
      expect(find.text('曲目2'), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // B. 8 首预览 + 查看全部
  // ---------------------------------------------------------------------------

  group('曲目 8 首预览与展开', () {
    testWidgets('先只摆 8 首，点「查看全部歌曲」摊开，播放仍入队全部 12 首', (tester) async {
      final state = AppState();
      final played = <String>[];
      final service = _FakeArtist(detail: _neteaseDetail(songCount: 12));
      await tester.pumpWidget(
        _host(service: service, state: state, played: played, opened: []),
      );
      await settle(tester);

      expect(find.text('曲目8'), findsOneWidget);
      expect(find.text('曲目9'), findsNothing);

      final expand = find.byKey(const ValueKey('artist-songs-expand'));
      expect(expand, findsOneWidget);
      expect(find.text('查看全部歌曲'), findsOneWidget);
      expect(find.text('共 12 首'), findsOneWidget);

      await tester.ensureVisible(expand);
      await tester.pump();
      await tester.tap(expand);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.text('曲目9'), findsOneWidget);
      expect(find.text('曲目12'), findsOneWidget);
      expect(find.byKey(const ValueKey('artist-songs-expand')), findsNothing);

      // 播放：整份 12 首入队，而不是画出来的 8 首。
      await tester.ensureVisible(find.text('曲目1'));
      await tester.pump();
      await tester.tap(find.text('曲目1'));
      await tester.pump();
      await tester.pump();

      expect(played, hasLength(1));
      expect(state.queue.length, 12);
      expect(state.queue.index, 0);
    });

    testWidgets('下面没有别的段落时不折到 8 首（大列表照旧全量懒加载）', (tester) async {
      final service = _FakeArtist(
        detail: _neteaseDetail(songCount: 30, albums: const <ArtistAlbum>[]),
      );
      await tester.pumpWidget(
        _host(service: service, state: AppState(), played: [], opened: []),
      );
      await settle(tester);

      expect(find.byKey(const ValueKey('artist-songs-expand')), findsNothing);
      expect(find.text('曲目9'), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // C. 专辑双排序
  // ---------------------------------------------------------------------------

  group('专辑排序：热门 ↔ 发布时间', () {
    testWidgets('按发行日期倒序排横排，切回热门恢复原顺序', (tester) async {
      final albums = <ArtistAlbum>[
        const ArtistAlbum(
          id: 21,
          name: '甲盘',
          date: '2020.05.01',
          trackCount: 10,
        ),
        const ArtistAlbum(
          id: 22,
          name: '乙盘',
          date: '2023.03.03',
          trackCount: 10,
        ),
        const ArtistAlbum(
          id: 23,
          name: '丙盘',
          date: '2026.01.01',
          trackCount: 10,
        ),
      ];
      final service = _FakeArtist(
        detail: _neteaseDetail(songCount: 2, albums: albums),
      );
      await tester.pumpWidget(
        _host(service: service, state: AppState(), played: [], opened: []),
      );
      await settle(tester);

      // 最新发布永远是日期最大的那张，不进横排。
      expect(find.text('最新发布'), findsOneWidget);
      expect(find.text('丙盘'), findsWidgets);

      double xOf(String name) => tester.getTopLeft(find.text(name)).dx;
      expect(xOf('甲盘'), lessThan(xOf('乙盘')));

      await tester.tap(find.byKey(const ValueKey('artist-album-sort-latest')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      // 2023 > 2020：乙排到甲前面。
      expect(xOf('乙盘'), lessThan(xOf('甲盘')));

      await tester.tap(find.byKey(const ValueKey('artist-album-sort-hot')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(xOf('甲盘'), lessThan(xOf('乙盘')));
    });
  });

  // ---------------------------------------------------------------------------
  // D. 全部专辑表
  // ---------------------------------------------------------------------------

  group('全部专辑表', () {
    // 单曲排前面：两列网格的第一行就同时有单曲与专辑，筛选断言才看得见。
    const singlesFirst = <ArtistAlbum>[
      ArtistAlbum(id: 37, name: '单曲一', date: '2024.01.01', trackCount: 1),
      ArtistAlbum(id: 38, name: '单曲二', date: '2024.02.02', trackCount: 2),
      ArtistAlbum(id: 31, name: '全专一', date: '2019.01.01', trackCount: 10),
      ArtistAlbum(id: 32, name: '全专二', date: '2018.01.01', trackCount: 10),
      ArtistAlbum(id: 33, name: '全专三', date: '2017.01.01', trackCount: 11),
      ArtistAlbum(id: 34, name: '全专四', date: '2016.01.01', trackCount: 12),
      ArtistAlbum(id: 35, name: '全专五', date: '2015.01.01', trackCount: 9),
      ArtistAlbum(id: 36, name: '全专六', date: '2014.01.01', trackCount: 8),
    ];

    Finder tile(int id) =>
        find.byKey(ValueKey<String>('artist-albums-sheet-$id-'));

    testWidgets('专辑数超过 6 才有「全部」入口，筛选与点选都有效', (tester) async {
      final opened = <MusicPlaylist>[];
      final service = _FakeArtist(
        detail: _neteaseDetail(songCount: 3, albums: singlesFirst),
      );
      await tester.pumpWidget(
        _host(service: service, state: AppState(), played: [], opened: opened),
      );
      await settle(tester);

      final all = find.byKey(const ValueKey('artist-albums-all'));
      expect(all, findsOneWidget);
      await tester.tap(all);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('全部专辑 (8)'), findsOneWidget);
      expect(tile(37), findsOneWidget);
      expect(tile(31), findsOneWidget);

      // 只看专辑：单曲与 EP 退出网格。
      await tester.tap(
        find.byKey(const ValueKey<String>('artist-albums-filter-1')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(tile(31), findsOneWidget);
      expect(tile(37), findsNothing);

      // 只看单曲与 EP。
      await tester.tap(
        find.byKey(const ValueKey<String>('artist-albums-filter-2')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(tile(37), findsOneWidget);
      expect(tile(31), findsNothing);

      // 回到全部，点一张专辑 -> 表关掉、按 album 形态交给主壳。
      await tester.tap(
        find.byKey(const ValueKey<String>('artist-albums-filter-0')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(tile(31));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(opened, hasLength(1));
      expect(opened.single.kind, 'album');
      expect(opened.single.id, 31);
      expect(find.text('全部专辑 (8)'), findsNothing);
    });

    testWidgets('专辑不多时没有「全部」入口', (tester) async {
      final service = _FakeArtist(
        detail: _neteaseDetail(
          songCount: 2,
          albums: singlesFirst.take(3).toList(),
        ),
      );
      await tester.pumpWidget(
        _host(service: service, state: AppState(), played: [], opened: []),
      );
      await settle(tester);
      expect(find.byKey(const ValueKey('artist-albums-all')), findsNothing);
    });
  });

  // ---------------------------------------------------------------------------
  // E. 原地换源
  // ---------------------------------------------------------------------------

  group('多平台原地换源', () {
    ArtistDetail qqDetail() => ArtistDetail(
      profile: const ArtistProfile(
        id: 'mid001',
        source: MusicSearchSource.qq,
        name: '周杰伦',
        songCount: 2,
        albumCount: 1,
      ),
      albums: const <ArtistAlbum>[
        ArtistAlbum(id: 900, name: 'QQ专辑', date: '2021.01.01', trackCount: 5),
      ],
      songs: const <MusicSong>[
        MusicSong(id: 71, name: 'QQ曲目一', artist: '周杰伦', seconds: 210),
        MusicSong(id: 72, name: 'QQ曲目二', artist: '周杰伦', seconds: 220),
      ],
    );

    testWidgets('顶栏 ⋯ -> 切换音源平台 -> QQ：资料 / 曲目 / 专辑整页换掉', (tester) async {
      final service = _FakeArtist(
        detail: _neteaseDetail(songCount: 3),
        switched: qqDetail(),
      );
      await tester.pumpWidget(
        _host(service: service, state: AppState(), played: [], opened: []),
      );
      await settle(tester);

      expect(find.text('Jay Chou · 网易云 · 3 首歌曲 · 2 张专辑'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('artist-more')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.textContaining('切换音源平台'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // 四个可切换平台，当前那个打勾。
      for (final id in <String>['wy', 'qq', 'kg', 'kw']) {
        expect(
          find.byKey(ValueKey<String>('artist-source-$id')),
          findsOneWidget,
        );
      }
      expect(find.text('网易云'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey<String>('artist-source-qq')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(service.switchCalls, 1);
      expect(toastMsg.value, '已切换到 QQ音乐');
      // 整页换成 QQ 那一份：档案行、曲目、专辑都变了。
      expect(find.text('QQ音乐 · 2 首歌曲 · 1 张专辑'), findsOneWidget);
      expect(find.text('QQ曲目一'), findsOneWidget);
      expect(find.text('QQ专辑'), findsWidgets);
      expect(find.text('曲目1'), findsNothing);
      await drain(tester);
    });

    testWidgets('点档案行也能换源；找不到人时保留当前歌手只弹一句', (tester) async {
      final service = _FakeArtist(
        detail: _neteaseDetail(songCount: 3),
        switched: qqDetail(),
        switchFails: true,
      );
      await tester.pumpWidget(
        _host(service: service, state: AppState(), played: [], opened: []),
      );
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('artist-source-switcher')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('切换音源平台'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('artist-source-qq')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(service.switchCalls, 1);
      expect(toastMsg.value, '在QQ音乐未找到「周杰伦」');
      // 页面原封不动：还是网易云那一位，曲目没有清空。
      expect(find.text('Jay Chou · 网易云 · 3 首歌曲 · 2 张专辑'), findsOneWidget);
      expect(find.text('曲目1'), findsOneWidget);
      await drain(tester);
    });
  });

  // ---------------------------------------------------------------------------
  // F. 宿主回调接线
  // ---------------------------------------------------------------------------

  group('宿主回调：下载 / 搜索', () {
    testWidgets('顶栏 ⋯ 菜单按 Apple Music 歌手页给齐动作', (tester) async {
      final downloads = <List<MusicSong>>[];
      final service = _FakeArtist(detail: _neteaseDetail(songCount: 3));
      await tester.pumpWidget(
        _host(
          service: service,
          state: AppState(),
          played: [],
          opened: [],
          onDownloadAll: (songs) async => downloads.add(songs),
          onSearchArtist: (_) {},
          onSearchSong: (_) {},
        ),
      );
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('artist-more')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // 收藏已经在顶栏爱心上，菜单里不再重复。
      expect(find.text('收藏歌手'), findsNothing);
      expect(find.text('置顶到音乐库'), findsOneWidget);
      expect(find.text('分享歌手'), findsOneWidget);
      expect(find.text('播放热门歌曲'), findsOneWidget);
      expect(find.text('切换音源平台（当前：网易云）'), findsOneWidget);
      expect(find.text('下载当前列表曲目'), findsOneWidget);
      expect(find.text('刷新资料'), findsOneWidget);

      await tester.tap(find.text('下载当前列表曲目'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(downloads, hasLength(1));
      expect(downloads.single, hasLength(3));
      await drain(tester);
    });

    testWidgets('曲目菜单：下载这首歌只传一首，搜其他音源拼歌名 + 歌手', (tester) async {
      final downloads = <List<MusicSong>>[];
      final queries = <String>[];
      final service = _FakeArtist(detail: _neteaseDetail(songCount: 3));
      await tester.pumpWidget(
        _host(
          service: service,
          state: AppState(),
          played: [],
          opened: [],
          onDownloadAll: (songs) async => downloads.add(songs),
          onSearchSong: queries.add,
        ),
      );
      await settle(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('artist-song-menu-1')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('下载这首歌'), findsOneWidget);
      await tester.tap(find.text('下载这首歌'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(downloads, hasLength(1));
      expect(downloads.single.single.name, '曲目1');

      await tester.tap(
        find.byKey(const ValueKey<String>('artist-song-menu-1')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('搜其他音源'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(queries, <String>['曲目1 周杰伦']);
      await drain(tester);
    });

    testWidgets('没接宿主回调时两处入口都不出现', (tester) async {
      final service = _FakeArtist(detail: _neteaseDetail(songCount: 3));
      await tester.pumpWidget(
        _host(service: service, state: AppState(), played: [], opened: []),
      );
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('artist-more')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('下载当前列表曲目'), findsNothing);
      expect(find.textContaining('切换音源平台'), findsOneWidget);
      await dismissMenu(tester);
      expect(
        find.byKey(const ValueKey<String>('ios-context-menu')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('artist-song-menu-1')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey<String>('ios-context-menu')),
        findsOneWidget,
      );
      expect(find.text('下一首播放'), findsOneWidget);
      expect(find.text('下载这首歌'), findsNothing);
      expect(find.text('搜其他音源'), findsNothing);
      await drain(tester);
    });
  });

  // ---------------------------------------------------------------------------
  // G. 跨平台懒加载相似艺人
  // ---------------------------------------------------------------------------

  group('跨平台相似艺人', () {
    ArtistDetail qqDetail({List<SimilarArtist> similar = const []}) =>
        ArtistDetail(
          profile: const ArtistProfile(
            id: 'mid001',
            source: MusicSearchSource.qq,
            name: '林俊杰',
            songCount: 2,
          ),
          albums: const <ArtistAlbum>[],
          songs: const <MusicSong>[
            MusicSong(id: 81, name: '江南', artist: '林俊杰', seconds: 260),
            MusicSong(id: 82, name: '一千年以后', artist: '林俊杰', seconds: 270),
          ],
          similarArtists: similar,
        );

    testWidgets('非网易云且首屏没有相似艺人时，后台 loadSimilar 补上那一排', (tester) async {
      final service = _FakeArtist(
        detail: qqDetail(),
        similar: const <SimilarArtist>[
          SimilarArtist(id: '6452', name: '周杰伦', source: 'wy'),
        ],
      );
      await tester.pumpWidget(
        _host(
          service: service,
          state: AppState(),
          played: [],
          opened: [],
          row: _qqRow,
        ),
      );
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 120));

      expect(service.similarCalls, 1);
      final section = find.byKey(
        const ValueKey<String>('artist-similar-section'),
      );
      await tester.ensureVisible(section);
      await tester.pump();
      expect(section, findsOneWidget);
      expect(find.text('相似艺人'), findsOneWidget);
      expect(find.text('周杰伦'), findsOneWidget);
    });

    testWidgets('首屏已经带了相似艺人就不再额外取一次', (tester) async {
      final service = _FakeArtist(
        detail: qqDetail(
          similar: const <SimilarArtist>[
            SimilarArtist(id: '1', name: '王力宏', source: 'wy'),
          ],
        ),
      );
      await tester.pumpWidget(
        _host(
          service: service,
          state: AppState(),
          played: [],
          opened: [],
          row: _qqRow,
        ),
      );
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 120));

      expect(service.similarCalls, 0);
      expect(find.text('王力宏'), findsOneWidget);
    });

    testWidgets('网易云空相似艺人不触发跨平台补取', (tester) async {
      final service = _FakeArtist(detail: _neteaseDetail(songCount: 2));
      await tester.pumpWidget(
        _host(service: service, state: AppState(), played: [], opened: []),
      );
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 120));
      expect(service.similarCalls, 0);
    });
  });

  // ---------------------------------------------------------------------------
  // H. 兜底匹配提示
  // ---------------------------------------------------------------------------

  testWidgets('详情平台与点进来的行平台不一致时，档案行下面补一句自动匹配', (tester) async {
    final service = _FakeArtist(
      detail: ArtistDetail(
        profile: const ArtistProfile(
          id: '5566',
          source: MusicSearchSource.kugou,
          name: '合成歌手',
          songCount: 1,
        ),
        songs: const <MusicSong>[
          MusicSong(id: 1, name: '兜底曲目', artist: '合成歌手', seconds: 200),
        ],
      ),
    );
    await tester.pumpWidget(
      _host(
        service: service,
        state: AppState(),
        played: [],
        opened: [],
        row: const MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.netease,
          id: 'album:1',
          title: '合成歌手',
        ),
      ),
    );
    await settle(tester);

    expect(find.text('已自动匹配 酷狗音乐 · 点按切换平台'), findsOneWidget);
    // 档案行文案本身一个字都没改。
    expect(find.text('酷狗音乐 · 1 首歌曲'), findsOneWidget);
  });

  // ---------------------------------------------------------------------------
  // I. 「最新发布」消闪（Issue #4）
  // ---------------------------------------------------------------------------

  for (final resume in [true, false]) {
    testWidgets('退场时专辑页返回，${resume ? "取消返回后继续一次" : "退出后不再更新"}', (tester) async {
      final gate = Completer<List<ArtistAlbum>>();
      final service = _PagedArtist(
        detail: _neteaseDetail(
          songCount: 6,
          albums: const [
            ArtistAlbum(id: 1, name: '初始最新', date: '2024.01.01'),
            ArtistAlbum(id: 2, name: '旧专辑', date: '2023.01.01'),
          ],
        ),
        firstPage: const [],
        lastPage: gate.future,
      );
      final page = _host(service: service, state: AppState(), played: [], opened: []);
      Future<void> show(bool enabled) async {
        await tester.pumpWidget(TickerMode(enabled: enabled, child: page));
        await settle(tester);
      }

      await show(true);
      expect(service.moreCalls, 1);
      await show(false);
      gate.complete(const [
        ArtistAlbum(id: 3, name: '新发布', date: '2026.01.01'),
      ]);
      await settle(tester);
      expect(find.text('新发布'), findsNothing);
      expect(find.text('初始最新'), findsOneWidget);
      if (resume) {
        await show(true);
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.descendant(
          of: find.byKey(const ValueKey('artist-latest-release')),
          matching: find.text('新发布'),
        ), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
      expect(service.moreCalls, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('分页途中「最新发布」不跟着换，全部拉完才切一次', (tester) async {
    final firstBatch = <ArtistAlbum>[
      const ArtistAlbum(
        id: 1,
        name: '首包最新',
        date: '2024.05.01',
        trackCount: 10,
      ),
      for (var i = 2; i <= 12; i++)
        ArtistAlbum(id: i, name: '旧专辑$i', date: '2020.01.01'),
    ];
    final secondPage = <ArtistAlbum>[
      const ArtistAlbum(
        id: 99,
        name: '更晚发布',
        date: '2026.09.30',
        trackCount: 12,
      ),
      for (var i = 13; i <= 24; i++)
        ArtistAlbum(id: i, name: '旧专辑$i', date: '2019.02.01'),
    ];
    final gate = Completer<List<ArtistAlbum>>();
    final service = _PagedArtist(
      detail: _neteaseDetail(albums: firstBatch, songCount: 6),
      firstPage: secondPage,
      lastPage: gate.future,
    );
    await tester.pumpWidget(
      _host(service: service, state: AppState(), played: [], opened: []),
    );
    await settle(tester);
    // 首包与第二页都已上屏，但「最新发布」仍是首包裁决的那张。
    Finder inLatestCard(String text) => find.descendant(
      of: find.byKey(const ValueKey('artist-latest-release')),
      matching: find.text(text),
    );
    expect(inLatestCard('首包最新'), findsOneWidget);
    expect(inLatestCard('更晚发布'), findsNothing);
    expect(service.moreCalls, greaterThanOrEqualTo(2));

    // 最后一页回来：只在这一刻切到真正最新的那张。
    gate.complete(const <ArtistAlbum>[]);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(inLatestCard('更晚发布'), findsOneWidget);
    expect(inLatestCard('首包最新'), findsNothing);
    // 卡片本身没有增删，只是内容被平滑替换。
    expect(find.byKey(const ValueKey('artist-latest-release')), findsOneWidget);
  });
}
