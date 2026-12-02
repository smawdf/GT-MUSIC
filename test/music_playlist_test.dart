import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 歌单详情页：曲目渲染、点一行开播（先入库再交给主壳）、失败与空态。
///
/// 网络一律走注入的 [MusicPlaylistPage.fetcher]，用例不联网也不 mock HttpClient。
const _playlist = MusicPlaylist(id: 9, name: '深夜书房', trackCount: 3);

const _songs = <MusicSong>[
  MusicSong(
    id: 1,
    name: '漠河舞厅',
    artist: '柳爽',
    album: '漠河舞厅·2022',
    seconds: 221,
  ),
  MusicSong(id: 2, name: '起风了', artist: '买辣椒也用券', seconds: 325),
  MusicSong(id: 3, name: '无时长', artist: '', seconds: 0),
];

Widget _host({
  required AppState state,
  required Future<void> Function(String bookId) onOpenBook,
  Future<List<MusicSong>> Function(MusicPlaylist playlist)? fetcher,
  Future<List<MusicSong>> Function(MusicPlaylist playlist, int offset)?
  pageFetcher,
  void Function(List<MusicSong> songs)? onDownloadAll,
}) {
  return MaterialApp(
    home: ModeScope(
      controller: ModeController(),
      child: MusicPlaylistPage(
        playlist: _playlist,
        state: state,
        onOpenBook: onOpenBook,
        onClose: () {},
        fetcher: fetcher,
        pageFetcher: pageFetcher,
        onDownloadAll: onDownloadAll,
      ),
    ),
  );
}

/// 首帧之后 _load 的 Future 才落地，setState 又排一帧；连 pump 两次到稳定态。
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
  // 与专辑页同一条：Apple 版式首屏高，默认 800x600 装不下曲目行。
  setUp(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(900, 2000);
    view.devicePixelRatio = 1.0;
    addTearDown(view.reset);
  });

  testWidgets('取到三首就渲染三行，显示时长与歌手副标题', (tester) async {
    final state = AppState();

    await tester.pumpWidget(
      _host(
        state: state,
        onOpenBook: (_) async {},
        fetcher: (_) async => _songs,
      ),
    );
    await _settle(tester);

    expect(find.text('漠河舞厅'), findsOneWidget);
    expect(find.text('3:41'), findsOneWidget);
    expect(find.text('柳爽 · 漠河舞厅·2022'), findsOneWidget);
    expect(find.text('起风了'), findsOneWidget);
    expect(find.text('5:25'), findsOneWidget);
    // 没有时长的曲子不写 0:00，那一格空着。
    expect(find.text('无时长'), findsOneWidget);
    expect(find.text('0:00'), findsNothing);
  });

  testWidgets('点一行：先把歌塞进内存库，再把本地 id 交给主壳开播', (tester) async {
    final state = AppState();
    final opened = <String>[];

    await tester.pumpWidget(
      _host(
        state: state,
        onOpenBook: (id) async => opened.add(id),
        fetcher: (_) async => _songs,
      ),
    );
    await _settle(tester);

    await tester.tap(find.text('起风了'));
    await tester.pump();

    expect(opened, ['w2']); // 网易云的本地 id 是 w + 歌曲 id
    final book = state.book('w2');
    expect(book, isNotNull);
    expect(book!.title, '起风了');
    // 单集专辑，rid 走 wy: 那条播放链路。
    expect(book.episodes.single.rid, 'wy:2');
  });

  testWidgets('取曲目失败显示重试；点重试会再取一次并渲染出来', (tester) async {
    final state = AppState();
    var calls = 0;

    Future<List<MusicSong>> fetcher(MusicPlaylist playlist) async {
      calls++;
      if (calls == 1) throw Exception('断网');
      return _songs;
    }

    await tester.pumpWidget(
      _host(state: state, onOpenBook: (_) async {}, fetcher: fetcher),
    );
    await _settle(tester);

    expect(find.text('取曲目失败，稍后再试'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await _settle(tester);

    expect(calls, 2);
    expect(find.text('取曲目失败，稍后再试'), findsNothing);
    expect(find.text('漠河舞厅'), findsOneWidget);
  });

  testWidgets('收藏歌单写进本地夹子；下载全部把整张曲目交给宿主', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    final downloaded = <List<MusicSong>>[];

    await tester.pumpWidget(
      _host(
        state: state,
        onOpenBook: (_) async {},
        fetcher: (_) async => _songs,
        onDownloadAll: downloaded.add,
      ),
    );
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('playlist-favorite')));
    await _settle(tester);
    final saved = await LibraryStore.load();
    expect(saved.single.kind, LibraryKind.playlist);
    expect(saved.single.id, '9');
    expect(find.byIcon(AppIcons.heartFilled), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('playlist-download')));
    await tester.pump();
    expect(downloaded.single.length, 3);
    expect(downloaded.single.first.name, '漠河舞厅');
    // toast 挂 2.1s 的计时器，收尾前让它走完，否则测试框架报 pending timer。
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('还有下一页时摆「加载更多」，点了把下一页接到尾巴上', (tester) async {
    final state = AppState();
    const five = MusicPlaylist(id: 77, name: '长歌单', trackCount: 5);
    var asked = -1;

    await tester.pumpWidget(
      MaterialApp(
        home: ModeScope(
          controller: ModeController(),
          child: MusicPlaylistPage(
            playlist: five,
            state: state,
            onOpenBook: (_) async {},
            onClose: () {},
            fetcher: (_) async => _songs,
            pageFetcher: (pl, offset) async {
              asked = offset;
              return const <MusicSong>[
                MusicSong(id: 4, name: '下一页甲', artist: '甲', seconds: 100),
                MusicSong(id: 5, name: '下一页乙', artist: '乙', seconds: 120),
              ];
            },
          ),
        ),
      ),
    );
    await _settle(tester);

    expect(find.text('加载更多'), findsOneWidget);
    expect(find.text('还剩 2 首'), findsOneWidget);

    await tester.tap(find.text('加载更多'));
    await _settle(tester);

    // 偏移按「已加载多少首」算，不是页码。
    expect(asked, 3);
    expect(find.text('下一页甲'), findsOneWidget);
    // 第五行在首屏之外，滚一下才画出来。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pump();
    expect(find.text('下一页乙'), findsOneWidget);
    // 5 首已经齐了，那行键要收起来。
    expect(find.text('加载更多'), findsNothing);
  });

  testWidgets('下一页回来空表就把「加载更多」收起来，不留死键', (tester) async {
    final state = AppState();
    const more = MusicPlaylist(id: 78, name: '短歌单', trackCount: 9);

    await tester.pumpWidget(
      MaterialApp(
        home: ModeScope(
          controller: ModeController(),
          child: MusicPlaylistPage(
            playlist: more,
            state: state,
            onOpenBook: (_) async {},
            onClose: () {},
            fetcher: (_) async => _songs,
            pageFetcher: (_, _) async => const <MusicSong>[],
          ),
        ),
      ),
    );
    await _settle(tester);
    expect(find.text('加载更多'), findsOneWidget);

    await tester.tap(find.text('加载更多'));
    await _settle(tester);

    expect(find.text('加载更多'), findsNothing);
    expect(find.text('漠河舞厅'), findsOneWidget);
  });

  testWidgets('空歌单给一句人话，不留空白页', (tester) async {
    final state = AppState();

    await tester.pumpWidget(
      _host(
        state: state,
        onOpenBook: (_) async {},
        fetcher: (_) async => const <MusicSong>[],
      ),
    );
    await _settle(tester);

    expect(find.text('这个歌单没有取到曲目'), findsOneWidget);
    expect(find.text('漠河舞厅'), findsNothing);
  });
}
