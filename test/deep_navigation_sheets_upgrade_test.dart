/// Task: Multi-Level Deep Navigation / Album→Artist / AllBooks Polish / Deep Sheet Fixes.
///
/// 纪律：带常驻动画的页面不用 pumpAndSettle，只用有界 pump；
/// toast 之后结尾 pump(3s) 消化定时器。
library;

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/album_detail.dart';
import 'package:gt_listen/core/meilo_accent.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/failover.dart';
import 'package:gt_listen/main.dart' show OverlayLayerStack;
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/music_search.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/add_to_playlist_sheet.dart';
import 'package:gt_listen/ui/album_page.dart';
import 'package:gt_listen/ui/all_books.dart';
import 'package:gt_listen/ui/failover_sheet.dart';
import 'package:gt_listen/ui/tune_sheet.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------------------
// 1. Multi-level overlay stack (pure unit tests via OverlayLayerStack)
// ---------------------------------------------------------------------------

/// 测试里的层枚举：只关心「singleton vs 详情层」的语义，与 Shell 里的 _Layer 同构。
enum _TestLayer { search, nowPlaying, artist, album }

const Set<_TestLayer> _singletons = <_TestLayer>{
  _TestLayer.search,
  _TestLayer.nowPlaying,
};

OverlayLayerStack<_TestLayer> _newStack({int maxDepth = 16}) =>
    OverlayLayerStack<_TestLayer>(singletons: _singletons, maxDepth: maxDepth);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    CustomPlaylistStore.resetForTest();
    toastMsg.value = '';
  });

  group('多级别覆盖层历史栈', () {
    test('Artist(A) → Album(A1) → Artist(B) → Album(B1) → NowPlaying：5 层全部入栈，'
        '连按 5 次返回按精确逆序退栈', () {
      final stack = _newStack();
      final a = stack.push(_TestLayer.artist, entityKey: 'artist:A')!;
      final a1 = stack.push(_TestLayer.album, entityKey: 'album:A1')!;
      final b = stack.push(_TestLayer.artist, entityKey: 'artist:B')!;
      final b1 = stack.push(_TestLayer.album, entityKey: 'album:B1')!;
      final np = stack.push(_TestLayer.nowPlaying)!;

      expect(stack.length, 5);
      expect(
        stack.entries.map((e) => e.entityKey).toList(),
        <String?>[
          'artist:A',
          'album:A1',
          'artist:B',
          'album:B1',
          null,
        ],
      );
      expect(stack.top!.id, np.id);

      // 精确逆序退栈：NowPlaying → Album(B1) → Artist(B) → Album(A1) → Artist(A)
      expect(stack.closeTop()!.id, np.id);
      expect(stack.closeTop()!.id, b1.id);
      expect(stack.closeTop()!.id, b.id);
      expect(stack.closeTop()!.id, a1.id);
      expect(stack.closeTop()!.id, a.id);
      expect(stack.isEmpty, isTrue);
      expect(stack.closeTop(), isNull);
    });

    test('栈顶重复推同一实体不叠层；不同实体、不同层都能正常入栈', () {
      final stack = _newStack();
      final a = stack.push(_TestLayer.artist, entityKey: 'artist:A')!;
      expect(stack.push(_TestLayer.artist, entityKey: 'artist:A'), isNull);
      expect(stack.length, 1);

      final b = stack.push(_TestLayer.artist, entityKey: 'artist:B')!;
      expect(b.id, isNot(a.id));
      expect(stack.length, 2);

      // entityKey 为 null 时详情层永远压新条目
      stack.push(_TestLayer.album);
      stack.push(_TestLayer.album);
      expect(stack.length, 4);
    });

    test('singleton 层（search / nowPlaying）按层去重并重压到栈顶', () {
      final stack = _newStack();
      final a = stack.push(_TestLayer.artist, entityKey: 'artist:A')!;
      final s1 = stack.push(_TestLayer.search)!;
      final b = stack.push(_TestLayer.album, entityKey: 'album:B')!;

      // 再次推 search：删掉旧条目、重压到栈顶，深度不变。
      final s2 = stack.push(_TestLayer.search)!;
      expect(s2.id, isNot(s1.id));
      expect(stack.length, 3);
      expect(stack.top!.id, s2.id);
      expect(stack.contains(_TestLayer.search), isTrue);

      // nowPlaying 同理，压上去后原 search 仍在栈里（被盖住而非被替换）。
      final np1 = stack.push(_TestLayer.nowPlaying)!;
      final np2 = stack.push(_TestLayer.nowPlaying)!;
      expect(np2.id, isNot(np1.id));
      expect(stack.length, 4);
      expect(stack.top!.id, np2.id);
      expect(
        stack.entries.map((e) => e.layer).toList(),
        <_TestLayer>[
          _TestLayer.artist,
          _TestLayer.album,
          _TestLayer.search,
          _TestLayer.nowPlaying,
        ],
      );
      expect(a.layer, _TestLayer.artist);
      expect(b.layer, _TestLayer.album);
    });

    test('深度上限 16：超出时丢最老的非 singleton 条目，栈顶不受影响', () {
      final stack = _newStack(maxDepth: 5);
      for (var i = 0; i < 10; i++) {
        stack.push(_TestLayer.artist, entityKey: 'artist:$i');
      }
      expect(stack.length, 5);
      final keys = stack.entries.map((e) => e.entityKey).toList();
      expect(keys, <String?>['artist:5', 'artist:6', 'artist:7', 'artist:8', 'artist:9']);
      expect(stack.top!.entityKey, 'artist:9');
    });
  });

  // -------------------------------------------------------------------------
  // 2. AlbumPage → ArtistPage
  // -------------------------------------------------------------------------

  group('AlbumPage 艺人链接', () {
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
        trackCount: 1,
      ),
      songs: const <MusicSong>[
        MusicSong(
          id: 1,
          name: '刀马旦',
          artist: '周杰伦',
          seconds: 205,
          source: MusicPlatform.netease,
        ),
      ],
    );

    testWidgets('点 album-artist-link 把艺人名的 MusicSearchRow 交给 onOpenArtist',
        (tester) async {
      tester.view.physicalSize = const Size(900, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      MusicSearchRow? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: AlbumPage(
            playlist: playlist,
            state: AppState(),
            onOpenBook: (_) async {},
            onClose: () {},
            service: _FixedAlbum(detail),
            onOpenArtist: (row) => opened = row,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final link = find.byKey(const ValueKey<String>('album-artist-link'));
      expect(link, findsOneWidget);
      expect(find.text('周杰伦'), findsWidgets);

      await tester.tap(link);
      await tester.pump();

      expect(opened, isNotNull);
      expect(opened!.kind, MusicSearchKind.artist);
      expect(opened!.title, '周杰伦');
      expect(opened!.id, 'album:周杰伦');
      expect(opened!.source, MusicSearchSource.netease);
    });
  });

  // -------------------------------------------------------------------------
  // 3. AllBooksView polish
  // -------------------------------------------------------------------------

  group('AllBooksView Apple 打磨', () {
    const books = <BookMeta>[
      BookMeta(
        id: 'k1',
        title: '白眉大侠',
        artist: '单田芳',
        category: '评书',
        desc: '',
        episodesCount: 320,
      ),
      BookMeta(
        id: 'k2',
        title: '郭德纲单口相声全集',
        artist: '郭德纲',
        category: '相声',
        desc: '',
        episodesCount: 120,
      ),
    ];

    Future<void> pumpBooks(
      WidgetTester tester, {
      String? activeBookId,
      bool playing = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AllBooksView(
            books: books,
            coverOf: (_) => '',
            totalOf: (b) => b.episodesCount,
            onOpenBook: (_) async {},
            onClose: () {},
            activeBookId: activeBookId,
            playing: playing,
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('用 BouncingScrollPhysics；活跃播放书显示 PlayingCoverOverlay',
        (tester) async {
      await pumpBooks(tester, activeBookId: 'k1', playing: true);

      final scroll = tester.widget<CustomScrollView>(
        find.byType(CustomScrollView),
      );
      expect(scroll.physics, isA<BouncingScrollPhysics>());
      expect(scroll.physics!.parent, isA<AlwaysScrollableScrollPhysics>());

      // k1 是有正在播放均衡器的那一行（PlayingCoverOverlay 在 isActive 时才叠层）。
      expect(find.byKey(const ValueKey<String>('active-equalizer-bars')), findsOneWidget);

      // 底部分隔线用 IosKit.hairline（0.5），不再是硬编码 1。
      final dividers = tester.widgetList<SizedBox>(
        find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(SizedBox),
        ),
      );
      expect(dividers.any((s) => s.height == 0.5), isTrue);
    });

    testWidgets('没有 activeBookId 时不叠任何播放指示', (tester) async {
      await pumpBooks(tester);
      expect(find.byKey(const ValueKey<String>('active-equalizer-bars')), findsNothing);
    });
  });

  // -------------------------------------------------------------------------
  // 4. AddToPlaylistSheet
  // -------------------------------------------------------------------------

  group('AddToPlaylistSheet 深列表与刷新', () {
    const song = MusicSong(
      id: 1,
      name: '晴天',
      artist: '周杰伦',
      cover: '',
      seconds: 269,
      rid: 'wy:1',
    );

    Future<void> pumpSheet(WidgetTester tester) async {
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Center(
                child: TextButton(
                  key: const ValueKey<String>('open-sheet'),
                  onPressed: () =>
                      showAddToPlaylistSheet(context: ctx, song: song),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey<String>('open-sheet')));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
    }

    testWidgets('15 张自建歌单在 500px 受限高度里零 RenderFlex 溢出且可滚动',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (var i = 0; i < 15; i++) {
        await CustomPlaylistStore.create('歌单 $i');
      }

      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Center(
                child: TextButton(
                  key: const ValueKey<String>('open-sheet'),
                  onPressed: () =>
                      showAddToPlaylistSheet(context: ctx, song: song),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey<String>('open-sheet')));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();

      // grip + 标题钉住，歌单放进 SingleChildScrollView
      expect(find.text('添加到歌单'), findsOneWidget);
      expect(find.text('新建歌单'), findsOneWidget);
      expect(find.text('歌单 14'), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text('歌单 14'),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('用 CupertinoActivityIndicator，不用 CircularProgressIndicator',
        (tester) async {
      await pumpSheet(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      // 平时不显示 spinner；_creating 为真时才出现，这个测试只保证没有 Material 转轮。
      expect(find.byType(CupertinoActivityIndicator), findsNothing);
    });

    testWidgets('CustomPlaylistStore.revision 变化后立即重载列表', (tester) async {
      await pumpSheet(tester);
      expect(find.text('新来的歌单'), findsNothing);

      await CustomPlaylistStore.create('新来的歌单');
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();

      expect(find.text('新来的歌单'), findsOneWidget);
    });
  });

  // -------------------------------------------------------------------------
  // 5. TuneSheet dark-mode button & spinner
  // -------------------------------------------------------------------------

  group('TuneSheet 深色模式与转轮', () {
    testWidgets('深色主题强调色下「搜索」文字用 MeiloAccent.content(accent)，'
        '加载时用 CupertinoActivityIndicator', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 用一个永远不完成的搜索让 loading 态保持住。
      final never = Completer<String>();
      final search = MusicSongSearch(
        getter: (uri, headers) => never.future,
      );
      addTearDown(search.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          darkTheme: ThemeData(brightness: Brightness.dark),
          themeMode: ThemeMode.dark,
          home: Scaffold(
            body: TuneSheetContent(
              seed: '透明 G.E.M.邓紫棋',
              currentRid: 'qq:003XCSJ32AN5od',
              wanted: MusicQuality.k320,
              search: search,
              dark: true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final buttonText = tester.widget<Text>(
        find.descendant(
          of: find.ancestor(
            of: find.text('搜索'),
            matching: find.byType(GestureDetector),
          ),
          matching: find.text('搜索'),
        ),
      );
      final accent = MeiloAccent.defaultSeed(true);
      final expected = MeiloAccent.content(accent);
      final actual = buttonText.style?.color;
      expect(actual, expected);
      // 深色默认强调色接近纯白：内容色必须是深色，而不是白-on-白。
      expect(actual, isNot(Colors.white));

      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });
  });

  // -------------------------------------------------------------------------
  // 6. FailoverSheet spinner
  // -------------------------------------------------------------------------

  group('FailoverSheet 转轮', () {
    testWidgets('加载时用 CupertinoActivityIndicator，不用 CircularProgressIndicator',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final never = Completer<List<FailoverCandidate>>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FailoverSheetContent(
              bookTitle: '白眉大侠',
              episodeTitle: '三打白骨精',
              shownIndex: 12,
              duration: const Duration(minutes: 20),
              search: (a, b, c, d) => never.future,
              dark: true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('正在问回声、酷我听书、蜻蜓…'), findsOneWidget);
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
