/// Task 37（Batch C4）：详情页 Apple Music 版式重构。
///
/// 纪律：无限动画（封面呼吸 / EqualizerBars）页面一律不用 pumpAndSettle；
/// showToast 之后结尾 pump(const Duration(seconds: 3)) 消化定时器；
/// 测试里绝不 dispose 任何 player。
library;

import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/album_detail.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/artist_detail.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/album_page.dart';
import 'package:gt_listen/ui/artist_page.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/custom_playlist_page.dart';
import 'package:gt_listen/ui/detail_scroll_header.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:gt_listen/ui/tint_face.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    CustomPlaylistStore.resetForTest();
    toastMsg.value = '';
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(900, 2400);
    view.devicePixelRatio = 1.0;
    addTearDown(view.reset);
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('DetailScrollTopBar 真毛玻璃', () {
    testWidgets('offset=0 无 BackdropFilter；滚过 260dp 后出现模糊与半透底色', (
      tester,
    ) async {
      final offset = ValueNotifier<double>(0);
      addTearDown(offset.dispose);
      Widget bar() => MaterialApp(
            home: Directionality(
              textDirection: TextDirection.ltr,
              child: DetailScrollTopBar(
                scrollOffset: offset,
                topInset: 0,
                title: '测试标题',
                titleKey: const ValueKey('topbar-title'),
                tintFace: const TintFace(Color(0xFF336699)),
                leading: const SizedBox(width: 42, height: 42),
                backdropKey: const ValueKey('topbar-backdrop'),
              ),
            ),
          );

      await tester.pumpWidget(bar());
      expect(find.byType(BackdropFilter), findsNothing);

      offset.value = 260;
      await tester.pump();
      expect(find.byType(BackdropFilter), findsOneWidget);
      final filter = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
      expect(filter.filter, isNotNull);
      // IosScrollEdgeBackdrop 现于 BackdropFilter 内用 CustomPaint dstIn 前景画笔羽化，
      // 避免外包 ShaderMask 建离屏层导致模糊采不到背后滚动内容。
      expect(
        find.descendant(
          of: find.byType(BackdropFilter),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
      );
      final box = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('topbar-backdrop')),
      );
      final deco = box.decoration as BoxDecoration;
      expect(deco.border, isNull);
      expect(deco.gradient, isA<LinearGradient>());
      final grad = deco.gradient! as LinearGradient;
      expect(grad.colors.first.a, closeTo(0.72, 1e-9));
      expect(grad.colors.last.a, 0.0);
    });
  });

  group('AlbumPage', () {
    const playlist = MusicPlaylist(
      id: 1901,
      name: 'Partners 拍档',
      source: MusicPlatform.netease,
      kind: 'album',
    );
    final detail = AlbumDetail(
      profile: AlbumProfile(
        id: '1901',
        source: MusicPlatform.netease,
        name: 'Partners 拍档',
        artist: '周杰伦',
        cover: '',
        trackCount: 2,
      ),
      songs: const <MusicSong>[
        MusicSong(
          id: 1,
          name: '上海一九四三',
          artist: '周杰伦',
          seconds: 200,
          source: MusicPlatform.netease,
        ),
        MusicSong(
          id: 2,
          name: '刀马旦',
          artist: '周杰伦',
          seconds: 240,
          source: MusicPlatform.netease,
        ),
      ],
    );

    Widget host(AppState state) => MaterialApp(
          home: AlbumPage(
            playlist: playlist,
            state: state,
            onOpenBook: (_) async {},
            onClose: () {},
            service: _FixedAlbum(detail),
          ),
        );

    testWidgets('双等宽播放 / 随机胶囊 + 等宽曲目序号，当前播曲目切换为 EqualizerBars', (
      tester,
    ) async {
      final state = AppState()
        ..bookId = musicBook(detail.songs.first).id
        ..playing = true;
      await tester.pumpWidget(host(state));
      await settle(tester);

      expect(find.byKey(const ValueKey('album-play')), findsOneWidget);
      expect(find.byKey(const ValueKey('album-shuffle')), findsOneWidget);
      expect(find.text('播放'), findsOneWidget);
      expect(find.text('随机播放'), findsOneWidget);

      // 曲目行只画一次大封面（头图），序号列不再重复封面。
      // 第 1 首正在播放，槽位换成 EqualizerBars；第 2 首显示等宽序号 '2'。
      expect(find.text('1'), findsNothing);
      expect(find.text('2'), findsOneWidget);
      expect(find.byType(CoverArt), findsOneWidget);

      final eqSlot = find.byKey(const ValueKey('album-track-index-eq'));
      expect(eqSlot, findsOneWidget);
      final eq = find.descendant(
        of: eqSlot,
        matching: find.byType(EqualizerBars),
      );
      expect(eq, findsOneWidget);
      expect(tester.widget<EqualizerBars>(eq).active, isTrue);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('album-song-row-1')),
          matching: eqSlot,
        ),
        findsOneWidget,
      );
    });
  });

  group('MusicPlaylistPage', () {
    const playlist = MusicPlaylist(
      id: 9,
      name: '深夜书房',
      trackCount: 2,
      source: MusicPlatform.netease,
    );
    const songs = <MusicSong>[
      MusicSong(id: 1, name: '漠河舞厅', artist: '柳爽', seconds: 221),
      MusicSong(id: 2, name: '起风了', artist: '买辣椒也用券', seconds: 325),
    ];

    Widget host({
      required AppState state,
      void Function(List<MusicSong>)? onDownloadAll,
    }) =>
        MaterialApp(
          home: ModeScope(
            controller: ModeController(),
            child: MusicPlaylistPage(
              playlist: playlist,
              state: state,
              onOpenBook: (_) async {},
              onClose: () {},
              fetcher: (_) async => songs,
              onDownloadAll: onDownloadAll,
            ),
          ),
        );

    testWidgets('渲染 playlist-play / playlist-shuffle；顶栏收藏与下载可点击', (
      tester,
    ) async {
      final downloaded = <List<MusicSong>>[];
      await tester.pumpWidget(
        host(state: AppState(), onDownloadAll: downloaded.add),
      );
      await settle(tester);

      expect(find.byKey(const ValueKey('playlist-play')), findsOneWidget);
      expect(find.byKey(const ValueKey('playlist-shuffle')), findsOneWidget);

      final favorite = find.byKey(const ValueKey('playlist-favorite'));
      final download = find.byKey(const ValueKey('playlist-download'));
      expect(favorite, findsOneWidget);
      expect(download, findsOneWidget);

      // 两枚按钮都在顶栏：titleKey 所在顶栏的子树内。
      final backdrop = find.byKey(const ValueKey('playlist-topbar-backdrop'));
      expect(
        find.descendant(of: backdrop, matching: favorite),
        findsOneWidget,
      );
      expect(
        find.descendant(of: backdrop, matching: download),
        findsOneWidget,
      );

      await tester.tap(favorite);
      await tester.pump();
      await tester.pump();
      expect(toastMsg.value, contains('已收藏'));
      await tester.pump(const Duration(seconds: 3));

      await tester.tap(download);
      await tester.pump();
      expect(downloaded.single.length, 2);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('随机播放把整张歌单打乱入队并从 0 起播', (tester) async {
      final state = AppState();
      await tester.pumpWidget(host(state: state));
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('playlist-shuffle')));
      await tester.pump();
      await tester.pump();

      expect(state.queue.length, 2);
      expect(state.queue.index, 0);
    });
  });

  group('ArtistPage', () {
    const row = MusicSearchRow(
      kind: MusicSearchKind.artist,
      source: MusicSearchSource.netease,
      id: '6452',
      title: '周杰伦',
    );
    final detail = ArtistDetail(
      profile: ArtistProfile(
        id: '6452',
        source: MusicSearchSource.netease,
        name: '周杰伦',
        cover: '',
        desc: '华语流行乐男歌手、音乐人。' * 12,
        songCount: 2,
      ),
      albums: const <ArtistAlbum>[
        ArtistAlbum(id: 11, name: '太阳之子', cover: '', trackCount: 2),
      ],
      songs: const <MusicSong>[
        MusicSong(id: 1, name: '屋顶', artist: '温岚', seconds: 319),
        MusicSong(id: 2, name: '布拉格广场', artist: '蔡依林', seconds: 294),
      ],
    );

    Widget host(AppState state) => MaterialApp(
          home: ArtistPage(
            row: row,
            state: state,
            onOpenBook: (_) async {},
            onOpenPlaylist: (_) {},
            onClose: () {},
            service: _FixedArtist(detail),
          ),
        );

    testWidgets('简介非空时渲染 about 卡；artist-play / shuffle / favorite 都在树上', (
      tester,
    ) async {
      final state = AppState();
      await tester.pumpWidget(host(state));
      await settle(tester);

      expect(find.byKey(const ValueKey('artist-about-section')), findsOneWidget);
      expect(find.text('关于 周杰伦'), findsOneWidget);
      // 「全部歌曲」之后才轮到简介：滚一下确保 sliver 已进入视口。
      await tester.drag(
        find.byType(CustomScrollView),
        const Offset(0, -700),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('artist-about-section')), findsOneWidget);

      expect(find.byKey(const ValueKey('artist-play')), findsOneWidget);
      expect(find.byKey(const ValueKey('artist-shuffle')), findsOneWidget);
      expect(find.byKey(const ValueKey('artist-favorite')), findsOneWidget);
      expect(find.text('专辑'), findsOneWidget);
      expect(find.text('太阳之子'), findsOneWidget);
    });

    testWidgets('播放 / 随机 / 收藏三键都有效', (tester) async {
      final state = AppState();
      final played = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ArtistPage(
            row: row,
            state: state,
            onOpenBook: (id) async => played.add(id),
            onOpenPlaylist: (_) {},
            onClose: () {},
            service: _FixedArtist(detail),
          ),
        ),
      );
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('artist-play')));
      await tester.pump();
      await tester.pump();
      expect(played, hasLength(1));
      expect(state.queue.length, 2);

      await tester.tap(find.byKey(const ValueKey('artist-shuffle')));
      await tester.pump();
      await tester.pump();
      expect(played, hasLength(2));
      expect(state.queue.shuffle, isTrue);

      await tester.tap(find.byKey(const ValueKey('artist-favorite')));
      await tester.pump();
      await tester.pump();
      expect(toastMsg.value, contains('已收藏'));
      await tester.pump(const Duration(seconds: 3));
    });
  });

  testWidgets('openCustomPlaylist 使用 CupertinoPageRoute 推入', (tester) async {
    final state = AppState();
    final observer = _RouteRecorder();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: <NavigatorObserver>[observer],
        home: Builder(
          builder: (context) => Center(
            child: TextButton(
              key: const ValueKey('open-custom'),
              onPressed: () => openCustomPlaylist(
                context,
                playlistId: 'missing',
                state: state,
                onOpenBook: (_) async {},
              ),
              child: const Text('打开自建歌单'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-custom')));
    await settle(tester);

    expect(observer.last, isA<CupertinoPageRoute<void>>());
  });
}

class _RouteRecorder extends NavigatorObserver {
  Route<dynamic>? last;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    last = route;
  }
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
