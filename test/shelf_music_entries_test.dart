import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/music_library_page.dart';
import 'package:gt_listen/ui/shelf.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// 音乐模式的库页：只留四个入口行，歌名与数量都不铺在外面（m67383 / m67686）。
/// 行的几何照 MeiloX 的 `GlasmioListRow`：52 高、图标 23 + 12 间距 + 一行字，
/// 副标那种说明文案一律不写，点不动的行改用 toast 说话。
const _song = MusicSong(
  id: 1,
  name: '漠河舞厅',
  artist: '柳爽',
  album: '漠河舞厅·2022',
  seconds: 221,
);

Future<void> _pumpShelf(
  WidgetTester tester,
  AppState state, {
  required void Function(MusicListRequest request) onOpenMusicList,
}) async {
  await tester.pumpWidget(
    LiquidGlassWidgets.wrap(
      theme: const GlassThemeData(
        light: GlassThemeVariant.minimal,
        dark: GlassThemeVariant.minimal,
      ),
      child: MaterialApp(
        home: ModeScope(
          controller: ModeController(),
          child: Scaffold(
            body: ShelfView(
              state: state,
              palette: CoverPalette.fallback,
              onOpenBook: (id) async {},
              onOpenDiscover: () {},
              onOpenMusicList: onOpenMusicList,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() => toastMsg.value = '');

  testWidgets('入口行都在（含我的书库），歌名与数量都不铺在库页上', (tester) async {
    final state = AppState();
    final book = musicBook(_song);
    state.adoptRemote(book);
    state.history.add(
      HistoryEntry(
        id: book.id,
        sourceId: 'netease',
        remoteId: '1',
        title: book.title,
        artist: book.artist,
        cover: '',
        total: 1,
        ep: 1,
        atMillis: 1,
      ),
    );

    MusicListRequest? opened;
    await _pumpShelf(tester, state, onOpenMusicList: (r) => opened = r);
    await tester.pump();

    for (final row in MusicListKind.values) {
      expect(find.text(row.title), findsOneWidget);
    }
    // 歌名留在二级页，条数也归二级页 —— 入口行只有一行字。
    expect(find.text('漠河舞厅'), findsNothing);
    expect(find.text('1 首'), findsNothing);

    await tester.tap(find.text('最近播放'));
    await tester.pump();
    expect(opened?.kind, MusicListKind.recent);
  });

  testWidgets('收藏档把本地收藏过的歌带进二级页', (tester) async {
    final state = AppState();
    final book = musicBook(_song);
    state.adoptRemote(book);
    state.toggleFavOf(book.id);

    MusicListRequest? opened;
    await _pumpShelf(tester, state, onOpenMusicList: (r) => opened = r);
    await tester.pump();

    await tester.tap(find.text('我的收藏'));
    await tester.pump();
    expect(opened?.kind, MusicListKind.favorites);
  });

  testWidgets('我的书库：收过的有声书进这一档，点开交给二级页', (tester) async {
    final state = AppState();
    state.adoptRemote(
      const BookAudio(
        id: '580137',
        albumId: 101176,
        title: '白眉大侠',
        artist: '单田芳',
        total: 2,
        cover: '',
        palette: null,
        episodes: <Episode>[
          Episode(index: 1, rid: '580137:1', name: '第一回', duration: 1500),
        ],
      ),
    );
    state.toggleFavOf('580137');

    MusicListRequest? opened;
    await _pumpShelf(tester, state, onOpenMusicList: (r) => opened = r);
    await tester.pump();

    await tester.tap(find.text('我的书库'));
    await tester.pump();
    expect(opened?.kind, MusicListKind.favoriteBooks);
  });

  testWidgets('我的书库空着时给一句实话，不开空页', (tester) async {
    final state = AppState();
    MusicListRequest? opened;
    await _pumpShelf(tester, state, onOpenMusicList: (r) => opened = r);
    await tester.pump();

    await tester.tap(find.text('我的书库'));
    await tester.pump();
    expect(opened, isNull);
    expect(toastMsg.value, '还没有收藏的书');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('没登录时人气两档不跳转，改用 toast 说去哪儿登录', (tester) async {
    final state = AppState();
    MusicListRequest? opened;
    await _pumpShelf(tester, state, onOpenMusicList: (r) => opened = r);
    await tester.pump();

    await tester.tap(find.text('我喜欢'));
    await tester.pump();
    expect(opened, isNull);
    expect(toastMsg.value, contains('登录音乐账号'));
    // toast 的 2100ms 定时器不跑完，测试框架会判「Timer 还在排队」。
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('空的音乐分类直接进二级页，不再用 Toast 拦人', (tester) async {
    final state = AppState();
    MusicListRequest? opened;
    await _pumpShelf(tester, state, onOpenMusicList: (r) => opened = r);
    await tester.pump();

    Future<void> tapRow(String title) async {
      final row = find.text(title);
      await tester.ensureVisible(row);
      await tester.pump();
      await tester.tap(row);
      await tester.pump();
    }

    await tapRow('我的收藏');
    expect(opened?.kind, MusicListKind.favorites);

    opened = null;
    await tapRow('收藏的专辑');
    expect(opened?.kind, MusicListKind.favoriteAlbums);

    opened = null;
    await tapRow('收藏的歌手');
    expect(opened?.kind, MusicListKind.favoriteArtists);

    opened = null;
    await tapRow('收藏的歌单');
    expect(opened?.kind, MusicListKind.favoritePlaylists);

    opened = null;
    await tapRow('最近播放');
    expect(opened?.kind, MusicListKind.recent);
  });
}
