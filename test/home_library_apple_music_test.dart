/// Task 38（Batch D1）：首页 / 发现 / 音乐库 Apple Music 版式升级的守门测试。
///
/// 纪律：不 await player.dispose()；没有无限动画所以可以 pumpAndSettle；
/// 这里不弹 toast。
library;

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/ios/nav.dart';
import 'package:gt_listen/ui/music_library_page.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

MusicSong _song(int id, String cover) => MusicSong(
  id: id,
  name: '歌曲 $id',
  artist: '歌手 $id',
  cover: cover,
  seconds: 200,
  rid: 'wy:$id',
);

Widget _wrap(Widget child) => LiquidGlassWidgets.wrap(
  theme: const GlassThemeData(
    light: GlassThemeVariant.minimal,
    dark: GlassThemeVariant.minimal,
  ),
  child: MaterialApp(home: child),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CustomPlaylist.mosaicCovers', () {
    test('少于 4 张：去重并跳过空封面', () {
      const pl = CustomPlaylist(
        id: 'p',
        name: '测试',
        songs: <MusicSong>[
          MusicSong(id: 1, name: 'a', artist: '', cover: 'a.jpg'),
          MusicSong(id: 2, name: 'b', artist: '', cover: ''),
          MusicSong(id: 3, name: 'c', artist: '', cover: 'a.jpg'),
          MusicSong(id: 4, name: 'd', artist: '', cover: 'b.jpg'),
        ],
        createdAtMs: 0,
        updatedAtMs: 0,
      );
      expect(pl.mosaicCovers, <String>['a.jpg', 'b.jpg']);
    });

    test('多于 4 张：截断为 4 张', () {
      final pl = CustomPlaylist(
        id: 'p',
        name: '测试',
        songs: <MusicSong>[
          for (var i = 0; i < 8; i++) _song(i, 'cover-$i.jpg'),
        ],
        createdAtMs: 0,
        updatedAtMs: 0,
      );
      expect(pl.mosaicCovers, <String>[
        'cover-0.jpg',
        'cover-1.jpg',
        'cover-2.jpg',
        'cover-3.jpg',
      ]);
    });
  });

  testWidgets('PlaylistMosaicCover：4 张画 2×2 拼贴，2 张回落单封面', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const Column(
          children: <Widget>[
            PlaylistMosaicCover(
              covers: <String>['a.jpg', 'b.jpg', 'c.jpg', 'd.jpg'],
              size: 80,
              radius: 8,
            ),
            PlaylistMosaicCover(
              covers: <String>['a.jpg', 'b.jpg'],
              size: 80,
              radius: 8,
              showBorder: true,
            ),
          ],
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey<String>('playlist-mosaic-grid')),
      findsOneWidget,
    );
    // 拼贴 4 张 + 回落 1 张。
    expect(find.byType(CoverArt), findsNWidgets(5));
  });

  testWidgets('IosTopBar：progress=0 不挂标题与 BackdropFilter，0.8 两者都在', (
    tester,
  ) async {
    Widget barAt(double p) => _wrap(IosTopBar(progress: p, title: '首页'));

    await tester.pumpWidget(barAt(0));
    expect(find.text('首页'), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);

    await tester.pumpWidget(barAt(0.8));
    expect(find.text('首页'), findsOneWidget);
    final filters = tester.widgetList<BackdropFilter>(
      find.byType(BackdropFilter),
    );
    expect(filters, isNotEmpty);
    final ui.ImageFilter? filter = filters.first.filter;
    expect(filter, isNotNull);
  });

  group('MusicListPage · Apple Music 二级页', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    Future<void> pumpList(
      WidgetTester tester,
      MusicListRequest request, {
      void Function(MusicPlaylist)? onOpenPlaylist,
    }) async {
      await tester.pumpWidget(
        _wrap(
          MusicListPage(
            request: request,
            state: AppState(),
            onOpenBook: (id) async {},
            onOpenPlaylist: onOpenPlaylist,
            onClose: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('收藏的专辑滚动时复用网格，宽度变化时重新计算尺寸', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 760);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues(<String, Object>{
        'library.v1': <String>[
          for (var i = 0; i < 50; i++)
            jsonEncode(
              LibraryEntry(
                kind: LibraryKind.album,
                sourceId: 'wy',
                id: '$i',
                name: '专辑 $i',
                artist: '歌手',
              ).toJson(),
            ),
        ],
      });
      await pumpList(
        tester,
        const MusicListRequest(MusicListKind.favoriteAlbums),
      );
      final grid = find.byKey(const ValueKey<String>('albums-grid-view'));
      final scroll = Scrollable.of(tester.element(grid)).position;
      final initial = tester.widget<SliverGrid>(grid);
      scroll.jumpTo(240);
      await tester.pump();
      expect(tester.widget<SliverGrid>(grid), same(initial));
      tester.view.physicalSize = const Size(600, 760);
      await tester.pump();
      expect(tester.widget<SliverGrid>(grid), isNot(same(initial)));
    });

    testWidgets('收藏的专辑：默认 2 列网格，点击可开专辑，切钮回列表', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'library.v1': <String>[
          jsonEncode(
            LibraryEntry(
              kind: LibraryKind.album,
              sourceId: 'wy',
              id: '1901',
              name: 'Partners 拍档',
              artist: '周杰伦',
              date: '2002.04.26',
              trackCount: 13,
            ).toJson(),
          ),
        ],
      });
      MusicPlaylist? opened;
      await pumpList(
        tester,
        const MusicListRequest(MusicListKind.favoriteAlbums),
        onOpenPlaylist: (pl) => opened = pl,
      );

      expect(
        find.byKey(const ValueKey<String>('albums-grid-view')),
        findsOneWidget,
      );
      expect(find.text('Partners 拍档'), findsOneWidget);
      // 网格副标只报艺人名，避免日期 + 首数被截断。
      expect(find.text('周杰伦'), findsOneWidget);

      await tester.tap(find.text('Partners 拍档'));
      await tester.pump();
      expect(opened, isNotNull);
      expect(opened!.id, 1901);

      await tester.tap(
        find.byKey(const ValueKey<String>('albums-layout-toggle')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('albums-grid-view')),
        findsNothing,
      );
      expect(find.text('Partners 拍档'), findsOneWidget);
    });

    testWidgets('收藏的歌手：头像使用正圆半径（radius >= 22）', (tester) async {
      final view = TestWidgetsFlutterBinding.ensureInitialized()
          .platformDispatcher
          .views
          .first;
      final oldSize = view.physicalSize;
      final oldDpr = view.devicePixelRatio;
      view.physicalSize = const Size(390, 844);
      view.devicePixelRatio = 1.0;
      addTearDown(() {
        view.physicalSize = oldSize;
        view.devicePixelRatio = oldDpr;
      });
      SharedPreferences.setMockInitialValues(<String, Object>{
        'library.v1': <String>[
          jsonEncode(
            LibraryEntry(
              kind: LibraryKind.artist,
              sourceId: 'wy',
              id: '6452',
              name: '周杰伦',
              aliases: 'Jay Chou',
              trackCount: 591,
            ).toJson(),
          ),
        ],
      });
      await pumpList(
        tester,
        const MusicListRequest(MusicListKind.favoriteArtists),
      );

      final covers = tester.widgetList<CoverArt>(find.byType(CoverArt));
      expect(covers, isNotEmpty);
      expect(covers.first.radius, greaterThanOrEqualTo(22));
    });
  });
}
