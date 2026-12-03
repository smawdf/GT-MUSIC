import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/music_library_page.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 音乐库的二级列表页（最近播放 / 我喜欢 / 我的歌单 / 我的收藏）。
///
/// 这一页是「库页只留四个入口行」的另一半：入口行点进来的内容全在这里，
/// 所以四档各自的口径（state 里的历史与收藏、请求带上来的人气两档）
/// 都要有用例盯着。
const _songs = <MusicSong>[
  MusicSong(
    id: 1,
    name: '漠河舞厅',
    artist: '柳爽',
    album: '漠河舞厅·2022',
    seconds: 221,
  ),
  MusicSong(id: 2, name: '起风了', artist: '买辣椒也用券', seconds: 325),
];

const _lists = <MusicPlaylist>[
  MusicPlaylist(id: 9, name: '深夜书房', trackCount: 3),
  MusicPlaylist(id: 11, name: '通勤电音', trackCount: 12),
];

Widget _host({
  required AppState state,
  required MusicListRequest request,
  Future<void> Function(String bookId)? onOpenBook,
  Future<void> Function(String bookId, int ep)? onOpenHistory,
  void Function(MusicPlaylist playlist)? onOpenPlaylist,
  void Function(MusicSearchRow row)? onOpenArtist,
  VoidCallback? onClose,
}) {
  return LiquidGlassWidgets.wrap(
    theme: const GlassThemeData(
      light: GlassThemeVariant.minimal,
      dark: GlassThemeVariant.minimal,
    ),
    child: MaterialApp(
      home: MusicListPage(
        request: request,
        state: state,
        onOpenBook: onOpenBook ?? (id) async {},
        onOpenHistory: onOpenHistory,
        onOpenPlaylist: onOpenPlaylist,
        onOpenArtist: onOpenArtist,
        onClose: onClose ?? () {},
      ),
    ),
  );
}

/// 一集有声书：id 不带 wy: 前缀，用来验证「收藏档只收歌」。
BookAudio _audiobook() => const BookAudio(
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
);

void main() {
  testWidgets('我的歌单：逐行给名字与副标题，右上角计数论「个」', (tester) async {
    final state = AppState();
    MusicPlaylist? opened;
    await tester.pumpWidget(
      _host(
        state: state,
        request: const MusicListRequest(MusicListKind.playlists, lists: _lists),
        onOpenPlaylist: (pl) => opened = pl,
      ),
    );
    await tester.pump();

    expect(find.text('我的歌单'), findsOneWidget);
    expect(find.text('共 2 个歌单'), findsOneWidget);
    expect(find.text('深夜书房'), findsOneWidget);
    expect(find.text('通勤电音'), findsOneWidget);

    await tester.tap(find.text('通勤电音'));
    await tester.pump();
    expect(opened?.id, 11);
  });

  testWidgets('最近播放空着时给空态，且不画计数', (tester) async {
    final state = AppState();
    await tester.pumpWidget(
      _host(
        state: state,
        request: const MusicListRequest(MusicListKind.recent),
      ),
    );
    await tester.pump();

    expect(find.text('还没有听过的歌'), findsOneWidget);
    expect(find.text('去发现页挑一张歌单，点开就听'), findsOneWidget);
    expect(find.text('0 首'), findsNothing);
  });

  testWidgets('我的收藏只收歌：有声书归「我的书库」', (tester) async {
    final state = AppState();
    final song = musicBook(_songs.first);
    state.adoptRemote(song);
    state.toggleFavOf(song.id);
    final audiobook = _audiobook();
    state.adoptRemote(audiobook);
    state.toggleFavOf(audiobook.id);

    String? opened;
    await tester.pumpWidget(
      _host(
        state: state,
        request: const MusicListRequest(MusicListKind.favorites),
        onOpenBook: (id) async => opened = id,
      ),
    );
    await tester.pump();

    expect(find.text('漠河舞厅'), findsOneWidget);
    expect(find.text('白眉大侠'), findsNothing);
    expect(find.text('共 1 首歌曲'), findsOneWidget);

    await tester.tap(find.text('漠河舞厅'));
    await tester.pump();
    expect(opened, song.id);
  });

  testWidgets('我的书库：只列有声书，点开走 onOpenBook（内部按断点续播），计数论「本」', (tester) async {
    final state = AppState();
    final song = musicBook(_songs.first);
    state.adoptRemote(song);
    state.toggleFavOf(song.id);
    final audiobook = _audiobook();
    state.adoptRemote(audiobook);
    state.toggleFavOf(audiobook.id);
    // 历史里记着这本书听到第 2 回：旧实现在这里会走 onOpenHistory(bookId, 2)，
    // 只带回次、不带秒数；现在统一交给 onOpenBook —— 它绑的是
    // `_openBookFromLibrary`（resumeSaved: true），内部按
    // pending → resumeOf(ep + 秒) → history(ep) → startEp 精准续播，
    // 并自动 enqueueEpisodes 把整本回目铺进待播队列。
    state.history.add(
      HistoryEntry(
        id: audiobook.id,
        sourceId: 'echo',
        remoteId: '580137',
        title: '白眉大侠',
        artist: '单田芳',
        cover: '',
        total: 2,
        ep: 2,
        atMillis: 0,
      ),
    );

    String? openedBook;
    String? openedHistoryId;
    int? openedEp;
    await tester.pumpWidget(
      _host(
        state: state,
        request: const MusicListRequest(MusicListKind.favoriteBooks),
        onOpenBook: (id) async => openedBook = id,
        onOpenHistory: (id, ep) async {
          openedHistoryId = id;
          openedEp = ep;
        },
      ),
    );
    await tester.pump();

    // 只列书；副标报「艺人 · 共 N 回」；计数论「本」。
    expect(find.text('白眉大侠'), findsOneWidget);
    expect(find.text('单田芳 · 共 2 回'), findsOneWidget);
    expect(find.text('漠河舞厅'), findsNothing);
    expect(find.text('共 1 本'), findsOneWidget);

    await tester.tap(find.text('白眉大侠'));
    await tester.pump();
    expect(openedBook, audiobook.id);
    expect(openedHistoryId, isNull);
    expect(openedEp, isNull);
  });

  testWidgets('我的书库：当前暂停的回目走逐书续播入口，不按回目重开', (tester) async {
    final state = AppState();
    final audiobook = _audiobook();
    state.adoptRemote(audiobook);
    state.toggleFavOf(audiobook.id);
    state.bookId = audiobook.id;
    state.epIndex = 2;
    state.position = const Duration(minutes: 5);
    state.playing = false;
    state.history.add(
      HistoryEntry(
        id: audiobook.id,
        sourceId: 'echo',
        remoteId: '580137',
        title: '白眉大侠',
        artist: '单田芳',
        cover: '',
        total: 2,
        ep: 2,
        atMillis: 0,
      ),
    );

    String? openedBook;
    String? openedHistoryId;
    await tester.pumpWidget(
      _host(
        state: state,
        request: const MusicListRequest(MusicListKind.favoriteBooks),
        onOpenBook: (id) async => openedBook = id,
        onOpenHistory: (id, _) async => openedHistoryId = id,
      ),
    );
    await tester.pump();

    await tester.tap(find.text('白眉大侠'));
    await tester.pump();

    expect(openedBook, audiobook.id);
    expect(openedHistoryId, isNull);
  });

  testWidgets('我喜欢：点一首把整份列表入队，指针落在点的那首', (tester) async {
    final state = AppState();
    String? opened;
    await tester.pumpWidget(
      _host(
        state: state,
        request: const MusicListRequest(MusicListKind.liked, liked: _songs),
        onOpenBook: (id) async => opened = id,
      ),
    );
    await tester.pump();

    expect(find.text('起风了'), findsOneWidget);

    await tester.tap(find.text('起风了'));
    await tester.pump();

    expect(state.queue.length, 2);
    expect(state.queue.current?.bookId, musicBook(_songs[1]).id);
    expect(opened, musicBook(_songs[1]).id);
  });

  testWidgets('收藏的专辑：从 library.v1 读出来，点一行换出 album 歌单', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'library.v1': <String>[
        '{\"kind\":\"album\",\"source\":\"qq\",\"id\":\"000MkMni19ClKG\",\"name\":\"Partners 拍档\",\"artist\":\"周杰伦\",\"date\":\"2002.04.26\",\"trackCount\":13}',
      ],
    });
    final state = AppState();
    MusicPlaylist? opened;
    await tester.pumpWidget(
      _host(
        state: state,
        request: const MusicListRequest(MusicListKind.favoriteAlbums),
        onOpenPlaylist: (pl) => opened = pl,
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('收藏的专辑'), findsOneWidget);
    expect(find.text('Partners 拍档'), findsOneWidget);
    expect(find.text('周杰伦'), findsOneWidget);

    await tester.tap(find.text('Partners 拍档'));
    await tester.pump();
    expect(opened, isNotNull);
    expect(opened!.kind, 'album');
    expect(opened!.mid, '000MkMni19ClKG');
  });

  testWidgets('收藏的歌手：副标报别名与歌曲数，点一行交给主壳开艺术家页', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'library.v1': <String>[
        '{\"kind\":\"artist\",\"source\":\"wy\",\"id\":\"6452\",\"name\":\"周杰伦\",\"aliases\":\"Jay Chou / 周董\",\"trackCount\":591}',
      ],
    });
    final state = AppState();
    MusicSearchRow? opened;
    await tester.pumpWidget(
      _host(
        state: state,
        request: const MusicListRequest(MusicListKind.favoriteArtists),
        onOpenArtist: (row) => opened = row,
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('收藏的歌手'), findsOneWidget);
    expect(find.text('周杰伦'), findsOneWidget);
    expect(find.text('Jay Chou / 周董'), findsOneWidget);

    await tester.tap(find.text('周杰伦'));
    await tester.pump();
    expect(opened, isNotNull);
    expect(opened!.kind, MusicSearchKind.artist);
    expect(opened!.source, MusicSearchSource.netease);
    expect(opened!.id, '6452');
  });

  testWidgets('收藏的歌单：点一行开歌单，行尾删除键把它从夹子里抹掉', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'library.v1': <String>[
        '{"kind":"playlist","source":"wy","id":"3778678","name":"深夜书房","trackCount":42}',
        '{"kind":"playlist","source":"qq","id":"7301","name":"通勤电音"}',
      ],
    });
    final state = AppState();
    MusicPlaylist? opened;
    await tester.pumpWidget(
      _host(
        state: state,
        request: const MusicListRequest(MusicListKind.favoritePlaylists),
        onOpenPlaylist: (pl) => opened = pl,
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('收藏的歌单'), findsOneWidget);
    expect(find.text('深夜书房'), findsOneWidget);
    // 副标现在是「首数 · 平台」：跨平台收藏夹里要能看出是哪一家。
    expect(find.text('42 首 · 网易云'), findsOneWidget);
    expect(find.text('QQ音乐'), findsOneWidget);

    await tester.tap(find.text('深夜书房'));
    await tester.pump();
    expect(opened, isNotNull);
    expect(opened!.kind, 'playlist');
    expect(opened!.id, 3778678);

    // 行尾不再常驻垃圾桶：长按弹 Apple Music 上下文菜单取消收藏（问题 #17/#19）。
    await tester.longPress(find.text('深夜书房'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消收藏').last);
    await tester.pumpAndSettle();

    expect(find.text('深夜书房'), findsNothing);
    final left = await LibraryStore.load();
    expect(left.map((e) => e.name).toList(), <String>['通勤电音']);
  });
}
