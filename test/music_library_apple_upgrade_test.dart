/// Task 52：Apple Music 音乐库二级页的功能与打磨守门测试。
///
/// 覆盖搜索无结果空态、播放/随机播放双胶囊、底部安全留白、大标题淡出、
/// 网格长按菜单、歌曲行长按菜单、新建歌单 controller 生命周期与窄屏排版。
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/ios/nav.dart';
import 'package:gt_listen/ui/music_library_page.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

const List<MusicSong> _songs = <MusicSong>[
  MusicSong(id: 1, name: '漠河舞厅', artist: '柳爽', seconds: 200, rid: 'wy:1'),
  MusicSong(id: 2, name: '晴天', artist: '周杰伦', seconds: 260, rid: 'wy:2'),
  MusicSong(id: 3, name: '起风了', artist: '买辣椒也用券', seconds: 220, rid: 'wy:3'),
];

Widget _host({
  required AppState state,
  required MusicListRequest request,
  Future<void> Function(String bookId, int ep)? onOpenHistory,
  VoidCallback? onClose,
  Widget? trailing,
}) {
  return LiquidGlassWidgets.wrap(
    theme: const GlassThemeData(
      light: GlassThemeVariant.minimal,
      dark: GlassThemeVariant.minimal,
    ),
    child: MaterialApp(
      home: Scaffold(
        body: Column(
          children: <Widget>[
            Expanded(
              child: MusicListPage(
                request: request,
                state: state,
                onOpenBook: (id) async => openedBook = id,
                onOpenHistory: onOpenHistory,
                onOpenPlaylist: (_) {},
                onClose: onClose ?? () {},
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    ),
  );
}

String? openedBook;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    openedBook = null;
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpList(
    WidgetTester tester, {
    MusicListRequest request = const MusicListRequest(MusicListKind.liked),
    AppState? state,
    Future<void> Function(String bookId, int ep)? onOpenHistory,
    Size size = const Size(800, 1000),
    Widget? trailing,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _host(
        state: state ?? AppState(),
        request: request,
        onOpenHistory: onOpenHistory,
        trailing: trailing,
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('搜索 0 命中显示专用空态，清空后恢复全部行', (tester) async {
    await pumpList(
      tester,
      request: const MusicListRequest(MusicListKind.liked, liked: _songs),
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('library-filter-input')),
      'zzzz',
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('library-filter-empty')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('library-play-shuffle-bar')),
      findsNothing,
    );
    expect(find.text('没有找到“zzzz”'), findsOneWidget);
    expect(find.text('换个关键词试试'), findsOneWidget);
    expect(find.text('还没有红心的歌'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey<String>('library-filter-clear-btn')),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('library-filter-empty')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('library-play-shuffle-bar')),
      findsOneWidget,
    );
    expect(find.text('漠河舞厅'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('起风了'), findsOneWidget);
  });

  testWidgets('歌曲列表显示播放/随机播放栏；播放全部入队并打开第一首', (tester) async {
    final state = AppState();
    await pumpList(
      tester,
      state: state,
      request: const MusicListRequest(MusicListKind.liked, liked: _songs),
    );

    expect(
      find.byKey(const ValueKey<String>('library-play-shuffle-bar')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('library-play-all-btn')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('library-shuffle-all-btn')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('library-play-all-btn')),
    );
    await tester.pump();
    await tester.pump();

    expect(state.queue.length, _songs.length);
    expect(state.queue.current?.bookId, 'w${_songs.first.id}');
    expect(openedBook, musicBook(_songs.first).id);
  });

  testWidgets('随机播放打乱队列顺序，仍播放队列首曲', (tester) async {
    final state = AppState();
    await pumpList(
      tester,
      state: state,
      request: const MusicListRequest(MusicListKind.liked, liked: _songs),
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('library-shuffle-all-btn')),
    );
    await tester.pump();
    await tester.pump();

    expect(state.queue.length, _songs.length);
    expect(state.queue.shuffle, isTrue);
    final ids = state.queue.items.map((item) => item.bookId).toSet();
    expect(ids, <String>{for (final song in _songs) 'w${song.id}'});
    expect(state.queue.current?.bookId, isNotNull);
    expect(openedBook, isNotNull);
  });

  testWidgets('最近播放：Play All 按历史行第一首走 history 入口', (tester) async {
    final state = AppState();
    final song = musicBook(_songs.first);
    state.adoptRemote(song);
    state.history.add(
      HistoryEntry(
        id: song.id,
        sourceId: 'wy',
        remoteId: '1',
        title: song.title,
        artist: song.artist,
        cover: '',
        total: 1,
        ep: 2,
        atMillis: 0,
      ),
    );
    String? historyId;
    int? historyEp;
    await pumpList(
      tester,
      state: state,
      request: const MusicListRequest(MusicListKind.recent),
      onOpenHistory: (id, ep) async {
        historyId = id;
        historyEp = ep;
      },
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('library-play-all-btn')),
    );
    await tester.pump();
    await tester.pump();

    expect(historyId, song.id);
    expect(historyEp, 1);
    expect(openedBook, isNull);
  });

  testWidgets('favorites 显示操作栏；专辑/歌手等非歌曲列表不显示', (tester) async {
    final state = AppState();
    final book = musicBook(_songs.first);
    state.adoptRemote(book);
    state.toggleFavOf(book.id);
    await pumpList(
      tester,
      state: state,
      request: const MusicListRequest(MusicListKind.favorites),
    );
    expect(
      find.byKey(const ValueKey<String>('library-play-shuffle-bar')),
      findsOneWidget,
    );

    SharedPreferences.setMockInitialValues(<String, Object>{
      'library.v1': <String>[
        jsonEncode(
          LibraryEntry(
            kind: LibraryKind.album,
            sourceId: 'wy',
            id: '1901',
            name: 'Partners 拍档',
            artist: '周杰伦',
            trackCount: 13,
          ).toJson(),
        ),
        jsonEncode(
          LibraryEntry(
            kind: LibraryKind.artist,
            sourceId: 'wy',
            id: '6452',
            name: '周杰伦',
            trackCount: 10,
          ).toJson(),
        ),
      ],
    });
    await pumpList(
      tester,
      request: const MusicListRequest(MusicListKind.favoriteAlbums),
    );
    expect(
      find.byKey(const ValueKey<String>('library-play-shuffle-bar')),
      findsNothing,
    );
    await pumpList(
      tester,
      request: const MusicListRequest(MusicListKind.favoriteArtists),
    );
    expect(
      find.byKey(const ValueKey<String>('library-play-shuffle-bar')),
      findsNothing,
    );
  });

  testWidgets('底部留白包含 calculateBottomInset 的玻璃簇高度', (tester) async {
    const measured = 92.0;
    final state = AppState()
      ..bottomClusterHeight = measured
      ..playing = true;
    await pumpList(
      tester,
      state: state,
      request: const MusicListRequest(MusicListKind.liked, liked: _songs),
      size: const Size(360, 640),
    );

    final padding = tester.widgetList<SliverPadding>(
      find.byType(SliverPadding),
    );
    final bottoms = padding
        .where((p) => p.padding is EdgeInsets)
        .map((p) => (p.padding as EdgeInsets).bottom)
        .where((v) => v > 100)
        .toList();
    expect(
      bottoms,
      contains(
        calculateBottomInset(
              tester.element(find.byType(MusicListPage)),
              hasActiveTrack: true,
              measured: measured,
            ) +
            24,
      ),
    );
  });

  testWidgets('大标题透明度随页面真实滚动平滑降到 0', (tester) async {
    final many = List<MusicSong>.generate(
      20,
      (i) => MusicSong(
        id: i + 1,
        name: '曲目 ${i + 1}',
        artist: '歌手 ${i + 1}',
        seconds: 200,
        rid: 'wy:${i + 1}',
      ),
    );
    await pumpList(
      tester,
      request: MusicListRequest(MusicListKind.liked, liked: many),
      size: const Size(390, 640),
    );

    final titleKey = find.byKey(
      const ValueKey<String>('music-list-large-title'),
    );
    expect(titleKey, findsOneWidget);

    double currentOpacity() => tester
        .widget<Opacity>(
          find.ancestor(of: titleKey, matching: find.byType(Opacity)).first,
        )
        .opacity;

    expect(currentOpacity(), 1.0);

    final scrollView = tester.widget<CustomScrollView>(
      find.byType(CustomScrollView),
    );
    scrollView.controller!.jumpTo(20);
    await tester.pump();
    expect(currentOpacity(), lessThan(1.0));
    expect(currentOpacity(), greaterThan(0.0));

    scrollView.controller!.jumpTo(120);
    await tester.pump();
    expect(currentOpacity(), 0.0);
  });

  testWidgets('专辑网格使用 AppleCardPressable，长按打开「打开专辑」菜单', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'library.v1': <String>[
        jsonEncode(
          LibraryEntry(
            kind: LibraryKind.album,
            sourceId: 'wy',
            id: '1901',
            name: 'Partners 拍档',
            artist: '周杰伦',
            trackCount: 13,
          ).toJson(),
        ),
      ],
    });
    await pumpList(
      tester,
      request: const MusicListRequest(MusicListKind.favoriteAlbums),
    );
    await tester.pump();

    expect(
      find.ancestor(
        of: find.text('Partners 拍档'),
        matching: find.byType(AppleCardPressable),
      ),
      findsOneWidget,
    );

    final cell = find.ancestor(
      of: find.byType(AspectRatio),
      matching: find.byType(AppleCardPressable),
    );
    expect(cell, findsOneWidget);
    await tester.longPress(cell);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('打开专辑'), findsOneWidget);
    expect(find.text('取消收藏'), findsOneWidget);
  });

  testWidgets('歌曲行长按打开菜单，「下一首播放」插入队列', (tester) async {
    final state = AppState();
    await pumpList(
      tester,
      state: state,
      request: const MusicListRequest(MusicListKind.liked, liked: _songs),
    );

    final row = find.byKey(const ValueKey<String>('library-swipe-w2'));
    await tester.longPress(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('下一首播放'), findsOneWidget);
    expect(find.text('添加到队列末尾'), findsOneWidget);

    await tester.tap(find.text('下一首播放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(state.queue.length, 1);
    expect(state.queue.current?.bookId, 'w${_songs[1].id}');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('新建歌单对话框打开关闭不抛 controller 释放异常', (tester) async {
    await pumpList(
      tester,
      request: const MusicListRequest(MusicListKind.playlists),
    );

    await tester.tap(find.byKey(const ValueKey<String>('create-playlist-row')));
    await tester.pumpAndSettle();
    expect(find.text('新建歌单'), findsWidgets);
    expect(find.text('创建'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('创建'), findsNothing);
  });

  testWidgets('360×640 窄屏搜索 + 排序 + 操作栏同屏不溢出', (tester) async {
    await pumpList(
      tester,
      request: const MusicListRequest(MusicListKind.liked, liked: _songs),
      size: const Size(360, 640),
    );

    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey<String>('library-filter-input')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('library-sort-btn')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('library-play-all-btn')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('library-shuffle-all-btn')),
      findsOneWidget,
    );
  });

  testWidgets('Apple Music 顶栏：品牌红返回键 + 计数脚注，导航栏不再报数', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'library.v1': <String>[
        jsonEncode(
          LibraryEntry(
            kind: LibraryKind.album,
            sourceId: 'wy',
            id: '1901',
            name: 'Partners 拍档',
            artist: '周杰伦',
            trackCount: 13,
          ).toJson(),
        ),
      ],
    });
    await pumpList(
      tester,
      request: const MusicListRequest(MusicListKind.favoriteAlbums),
    );
    await tester.pump();

    expect(find.byType(IosBackButton), findsOneWidget);
    expect(find.text('资料库'), findsOneWidget);
    expect(find.text('共 1 张专辑'), findsOneWidget);
    // 旧的右上角计数「1 张」已移除。
    expect(find.text('1 张'), findsNothing);
  });

  testWidgets('收藏的歌手排序菜单不再出现「按歌手 A–Z」重复项', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'library.v1': <String>[
        jsonEncode(
          LibraryEntry(
            kind: LibraryKind.artist,
            sourceId: 'wy',
            id: '6452',
            name: '周杰伦',
            aliases: 'Jay Chou',
          ).toJson(),
        ),
      ],
    });
    await pumpList(
      tester,
      request: const MusicListRequest(MusicListKind.favoriteArtists),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey<String>('library-sort-btn')));
    await tester.pumpAndSettle();
    expect(find.text('按标题 A–Z'), findsOneWidget);
    expect(find.text('按歌手 A–Z'), findsNothing);
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
  });

  testWidgets('歌曲行尾是 ⋯ 菜单按钮，点开有下一首播放', (tester) async {
    await pumpList(
      tester,
      request: const MusicListRequest(MusicListKind.liked, liked: _songs),
    );
    expect(
      find.byKey(const ValueKey<String>('library-more-w1')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey<String>('library-more-w1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('下一首播放'), findsOneWidget);
    expect(find.text('添加到队列末尾'), findsOneWidget);
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
  });
}
