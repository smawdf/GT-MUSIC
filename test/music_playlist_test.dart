import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/playlist_pages.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:gt_listen/ui/toast.dart';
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
  MusicPlaylist playlist = _playlist,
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
        playlist: playlist,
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

  testWidgets('第一页已有匹配也会查到末页，偏移按去重前推进', (tester) async {
    final offsets = <int>[];
    await tester.pumpWidget(
      _host(
        playlist: const MusicPlaylist(id: 91, name: '多页搜索', trackCount: 6),
        state: AppState(),
        onOpenBook: (_) async {},
        fetcher: (_) async => _songs,
        pageFetcher: (_, offset) async {
          offsets.add(offset);
          if (offset == 3) {
            return [
              _songs.last,
              const MusicSong(id: 4, name: '中间曲', artist: '甲'),
            ];
          }
          return const [MusicSong(id: 5, name: '漠河末页', artist: '乙')];
        },
      ),
    );
    await _settle(tester);
    await tester.enterText(find.byType(EditableText), '漠河');
    await tester.pump(const Duration(milliseconds: 350));
    await _settle(tester);
    expect(find.text('漠河舞厅'), findsOneWidget);
    expect(find.text('漠河末页'), findsOneWidget);
    expect(offsets, [3, 5]);
  });

  testWidgets('下载与搜索共用在途页，失败后重试一次提交全量', (tester) async {
    final offsets = <int>[];
    final downloads = <List<MusicSong>>[];
    final gate = Completer<List<MusicSong>>();
    await tester.pumpWidget(
      _host(
        playlist: const MusicPlaylist(id: 92, name: '下载多页', trackCount: 5),
        state: AppState(),
        onOpenBook: (_) async {},
        onDownloadAll: downloads.add,
        fetcher: (_) async => _songs,
        pageFetcher: (_, offset) async {
          offsets.add(offset);
          if (offsets.length == 1) return gate.future;
          return const [
            MusicSong(id: 4, name: '补齐甲', artist: 'A'),
            MusicSong(id: 5, name: '补齐乙', artist: 'B'),
          ];
        },
      ),
    );
    await _settle(tester);
    final download = find.byKey(const ValueKey('playlist-download'));
    await tester.enterText(find.byType(EditableText), '补齐');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(download);
    await _settle(tester);
    expect(offsets, [3]);
    expect(downloads, isEmpty);
    expect(find.text('歌单内没有匹配的歌曲'), findsNothing);
    gate.completeError(Exception('temporary'));
    await _settle(tester);
    expect(downloads, isEmpty);
    expect(toastMsg.value, '曲目未能全部取完，请重试');
    expect(find.text('加载失败，点击重试'), findsOneWidget);
    await tester.tap(download);
    await _settle(tester);
    expect(offsets, [3, 3]);
    expect(downloads.single.map((song) => song.id), [1, 2, 3, 4, 5]);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('清空搜索停止继续取页，返回重复页不会反复请求或提交', (tester) async {
    final offsets = <int>[];
    final gate = Completer<List<MusicSong>>();
    final downloads = <List<MusicSong>>[];
    await tester.pumpWidget(
      _host(
        playlist: const MusicPlaylist(id: 93, name: '未知总数'),
        state: AppState(),
        onOpenBook: (_) async {},
        onDownloadAll: downloads.add,
        fetcher: (_) async => _songs,
        pageFetcher: (_, offset) async {
          offsets.add(offset);
          return gate.future;
        },
      ),
    );
    await _settle(tester);
    await tester.enterText(find.byType(EditableText), '找不到');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.enterText(find.byType(EditableText), '');
    gate.complete(const [MusicSong(id: 4, name: '新增', artist: '甲')]);
    await _settle(tester);
    expect(offsets, [3]);
    await tester.tap(find.byKey(const ValueKey('playlist-download')));
    await _settle(tester);
    expect(offsets, [3, 4]);
    expect(downloads, isEmpty);
    expect(find.text('加载失败，点击重试'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('播放和下载共享原始游标，去重后仍然补到最后一首', (tester) async {
    final offsets = <int>[];
    final downloads = <List<MusicSong>>[];
    final played = <String>[];
    final gate = Completer<List<MusicSong>>();
    final state = AppState();
    final page = _host(
      playlist: const MusicPlaylist(id: 94, name: '榜单', trackCount: 7),
      state: state,
      onOpenBook: (id) async => played.add(id),
      onDownloadAll: downloads.add,
      fetcher: (_) async => MusicSongPage(_songs, nextOffset: 4, hasMore: true),
      pageFetcher: (_, offset) async {
        offsets.add(offset);
        if (offset == 4) return gate.future;
        return MusicSongPage(const [
          MusicSong(id: 5, name: '最后一首', artist: '乙'),
        ], nextOffset: 7, hasMore: false);
      },
    );
    await tester.pumpWidget(TickerMode(enabled: true, child: page));
    await _settle(tester);
    await tester.tap(find.text('起风了'));
    await _settle(tester);
    expect(played, [musicBook(_songs[1]).id]);
    expect(state.queue.length, 3);
    await tester.tap(find.byKey(const ValueKey('playlist-download')));
    await _settle(tester);
    expect(offsets, [4]);
    gate.complete(MusicSongPage([
      _songs.last, const MusicSong(id: 4, name: '中间曲目', artist: '甲'),
    ], nextOffset: 6, hasMore: true));
    await _settle(tester);
    expect(offsets, [4, 6]);
    expect(state.queue.length, 5);
    expect(state.queue.current?.bookId, played.single);
    expect(downloads.single.map((song) => song.id), [1, 2, 3, 4, 5]);
    expect(find.text('最后一首'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('已知总数还有缺口，短包和空页都不能误报整单下载成功', (tester) async {
    final downloads = <List<MusicSong>>[];
    final offsets = <int>[];
    await tester.pumpWidget(_host(
      playlist: const MusicPlaylist(id: 95, name: '缺页', trackCount: 5),
      state: AppState(),
      onOpenBook: (_) async {},
      onDownloadAll: downloads.add,
      fetcher: (_) async => MusicSongPage(_songs, nextOffset: 3, hasMore: false),
      pageFetcher: (_, offset) async {
        offsets.add(offset);
        return MusicSongPage(const [], nextOffset: offset, hasMore: false);
      },
    ));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('playlist-download')));
    await _settle(tester);
    expect(offsets, [3]);
    expect(downloads, isEmpty);
    expect(find.text('加载失败，点击重试'), findsOneWidget);
    expect(toastMsg.value, '曲目未能全部取完，请重试');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('咪咕歌单的顶栏和歌曲菜单都不显示无效下载入口', (tester) async {
    final downloads = <List<MusicSong>>[];
    await tester.pumpWidget(_host(
      playlist: const MusicPlaylist(id: 96, name: '咪咕', source: MusicPlatform.migu),
      state: AppState(),
      onOpenBook: (_) async {},
      onDownloadAll: downloads.add,
      fetcher: (_) async => const [
        MusicSong(id: 10, name: '示例歌曲', artist: '甲', rid: 'mg:10:20', source: MusicPlatform.migu),
      ],
    ));
    await _settle(tester);
    expect(find.byKey(const ValueKey('playlist-download')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('playlist-song-menu-10')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('加入播放队列'), findsOneWidget);
    expect(find.text('下载这首歌'), findsNothing);
    expect(downloads, isEmpty);
  });

  test('未知总数取到空页正常结束，销毁后到达的分页不会写队列', () async {
    final state = AppState();
    state.queue.setSingle('first', 1);
    const playlist = MusicPlaylist(id: 97, name: '未知总数');
    final pages = PlaylistPages(playlist, _songs, fetchPage: (_, _) async => []);
    expect(await pages.loadMore(), isFalse);
    expect(pages.failed, isFalse);
    expect(pages.hasMore, isFalse);
    final gate = Completer<List<MusicSong>>();
    final delayed = PlaylistPages(playlist, _songs, fetchPage: (_, _) => gate.future);
    final pending = delayed.appendToQueue(state);
    state.dispose();
    gate.complete(const [MusicSong(id: 4, name: '晚到', artist: '甲')]);
    await pending;
    expect(state.queue.length, 1);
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
