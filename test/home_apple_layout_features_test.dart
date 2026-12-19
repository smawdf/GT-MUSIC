/// Task 46（Parallel Worker A）：首页 Apple Music 版式 / 账号入口 / 长按菜单 /
/// 为你精选 SnapRow / iOS 下拉刷新 / 活跃播放指示的守门测试。
///
/// 纪律：不 await player.dispose()；假 client 不出真网络；不弹 toast 断言。
library;

import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart' show CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/home.dart';
import 'package:gt_listen/ui/snap_row.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 只实现 [MusicClient] 出口的假客户端：给首页一段的网易云歌单 + 几首歌。
class _FakeMusicClient implements MusicClient {
  const _FakeMusicClient(this.newsItems, this.playlistItems);

  // 不能把字段叫 news/playlists：和接口方法 news()/playlists() 撞名。
  final List<MusicSong> newsItems;
  final List<MusicPlaylist> playlistItems;

  @override
  MusicPlatform get platform => MusicPlatform.netease;

  @override
  Future<List<MusicSong>> news() async => newsItems;

  @override
  Future<List<MusicPlaylist>> playlists({String? cat}) async => playlistItems;

  @override
  Future<List<MusicPlaylist>> toplists() async => const <MusicPlaylist>[];

  @override
  Future<List<MusicSong>> songs(MusicPlaylist playlist) async =>
      const <MusicSong>[];

  @override
  Future<List<MusicSong>> songsPage(
    MusicPlaylist playlist, {
    required int offset,
    int limit = 50,
  }) async => const <MusicSong>[];

  @override
  void close() {}
}

class _CountedSong extends MusicSong {
  _CountedSong(int id) : super(id: id, name: '单曲 $id', artist: '歌手');

  int subtitles = 0;
  int playbackIds = 0;

  @override
  String get subtitleCompact {
    subtitles++;
    return super.subtitleCompact;
  }

  @override
  String get playRid {
    playbackIds++;
    return super.playRid;
  }
}

MusicSong _song(int id) => MusicSong(
  id: id,
  name: '测试歌曲 $id',
  artist: '歌手 $id',
  cover: 'https://example.com/cover-$id.jpg',
  seconds: 200,
  rid: 'wy:$id',
);

MusicPlaylist _playlist(int id) => MusicPlaylist(
  id: id,
  name: '编辑精选 $id',
  cover: 'https://example.com/playlist-$id.jpg',
  desc: '一段编辑推荐',
  tag: '华语',
  trackCount: 20,
);

Widget _wrap(Widget child, {required ModeController mode}) =>
    LiquidGlassWidgets.wrap(
      theme: const GlassThemeData(
        light: GlassThemeVariant.minimal,
        dark: GlassThemeVariant.minimal,
      ),
      child: MaterialApp(
        home: ModeScope(controller: mode, child: child),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    MusicFeed.clearCache();
  });

  tearDown(() {
    MusicFeed.clearCache();
  });

  /// 预置一段网易云数据进内存缓存，让首页直接上屏（异步 load 命中缓存）。
  Future<void> seedFeed({
    required List<MusicSong> news,
    required List<MusicPlaylist> playlists,
  }) async {
    await MusicFeed.load(
      platform: MusicPlatform.netease,
      client: _FakeMusicClient(news, playlists),
    );
  }

  Future<HomeView> pumpHome(
    WidgetTester tester, {
    required AppState state,
    required ModeController mode,
    void Function()? onOpenAccount,
    void Function()? onOpenReplay,
    Future<List<MusicSong>> Function(MusicPlaylist)? loadPlaylist,
    Future<List<MusicSong>> Function(MusicPlaylist, int)? loadPlaylistPage,
    ValueChanged<MusicPlaylist>? onOpenPlaylist,
    Future<void> Function(String)? onOpenBook,
  }) async {
    tester.view.devicePixelRatio = 1;
    // 高视口：所有板块都在同一屏构建，方便比较纵向顺序。
    tester.view.physicalSize = const Size(390, 2200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // 只开一家，避免多平台混合导致重复板块。
    state.homeRecEnabledIds = const <String>['wy'];
    state.homeRecOrderIds = const <String>['wy'];
    await tester.pumpWidget(
      _wrap(
        HomeView(
          state: state,
          palette: CoverPalette.fallback,
          onOpenBook: onOpenBook ?? (id) async {},
          loadPlaylist: loadPlaylist,
          loadPlaylistPage: loadPlaylistPage,
          onOpenPlaylist: onOpenPlaylist,
          onOpenLibrary: () {},
          onOpenSearch: () {},
          onOpenAccount: onOpenAccount,
          onOpenReplay: onOpenReplay,
        ),
        mode: mode,
      ),
    );
    // _ensureMusic 是异步的：读盘 + 命中缓存 + setState；再等 AnimatedSwitcher
    // 淡入完成（220ms），否则新旧两棵子树同时在树上。
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    return tester.widget<HomeView>(find.byType(HomeView));
  }

  testWidgets('音乐首页：继续聆听在顶，其后按平台顺序出每日推荐、为你精选（SnapRow）', (tester) async {
    await seedFeed(
      news: <MusicSong>[_song(1), _song(2), _song(3)],
      playlists: <MusicPlaylist>[_playlist(10), _playlist(11)],
    );
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);
    final state = AppState();
    // 一条历史 → 「继续聆听」板块会出现。
    state.history.addAll(<HistoryEntry>[
      HistoryEntry(
        id: 'wy:999',
        sourceId: 'wy',
        remoteId: '999',
        title: '历史歌曲',
        artist: '历史歌手',
        cover: '',
        total: 1,
        ep: 1,
        atMillis: DateTime.now().millisecondsSinceEpoch,
      ),
    ]);
    await pumpHome(tester, state: state, mode: mode);

    final topPicks = find.byKey(const ValueKey<String>('home-top-picks'));
    expect(topPicks, findsOneWidget);
    expect(tester.widget<SnapRow>(topPicks), isA<SnapRow>());

    // 首页现在的排序口径 = 「按来源顺序，把每一家的首页依次完整摆出来」：
    // 继续聆听 → 该平台的每日推荐 → 该平台的歌单货架（为你精选）。
    final historyY = tester.getTopLeft(find.text('继续聆听')).dy;
    final dailyY = tester.getTopLeft(find.text('每日推荐')).dy;
    final topY = tester.getTopLeft(topPicks).dy;
    expect(historyY, lessThan(dailyY), reason: '继续聆听永远在最顶部');
    expect(dailyY, lessThan(topY), reason: '这一家的每日推荐先于它的歌单货架');

    // 每张 Top Picks 卡右下都有快捷播放键。
    expect(find.byKey(const ValueKey<String>('top-picks-play-0')), findsOneWidget);
  });

  testWidgets('精选播放键的 44dp 边缘可点击，圆钮保持原位，只请求一次并从首曲开播', (tester) async {
    final playlist = _playlist(10);
    await seedFeed(news: [], playlists: [playlist]);
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);
    final state = AppState();
    final gate = Completer<List<MusicSong>>();
    final requested = <MusicPlaylist>[];
    final details = <MusicPlaylist>[];
    final played = <String>[];
    await pumpHome(
      tester,
      state: state,
      mode: mode,
      onOpenPlaylist: details.add,
      onOpenBook: (id) async => played.add(id),
      loadPlaylist: (p) {
        requested.add(p);
        return gate.future;
      },
    );
    final button = find.byKey(const ValueKey('top-picks-play-0'));
    final hit = tester.getRect(button);
    expect(hit.size, const Size.square(44));
    final circle = find.descendant(
      of: button,
      matching: find.byWidgetPredicate(
        (w) => w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).shape == BoxShape.circle,
      ),
    );
    expect(tester.getSize(circle), const Size.square(32));
    expect(tester.getCenter(circle), hit.center);
    await tester.tapAt(hit.centerLeft + const Offset(2, 0));
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
    expect(requested, [playlist]);
    expect(details, isEmpty);
    final songs = [_song(1), _song(2)];
    gate.complete(songs);
    await tester.pump();
    expect(played, [musicBook(songs.first).id]);
    expect(state.queue.items.map((item) => item.bookId),
        songs.map((song) => musicBook(song).id));
    await tester.tap(find.text(playlist.name));
    expect(details, [playlist]);
  });

  testWidgets('切歌后迟到的快捷播放请求不覆盖新队列', (tester) async {
    await seedFeed(news: [], playlists: [_playlist(10)]);
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);
    final state = AppState();
    final gate = Completer<List<MusicSong>>();
    final played = <String>[];
    await pumpHome(
      tester,
      state: state,
      mode: mode,
      onOpenBook: (id) async => played.add(id),
      loadPlaylist: (_) => gate.future,
    );
    await tester.tap(find.byKey(const ValueKey('top-picks-play-0')));
    state.queue.setSingle('new-selection', 1);
    gate.complete([_song(1)]);
    await tester.pump();
    expect(played, isEmpty);
    expect(state.queue.current?.bookId, 'new-selection');
  });

  testWidgets('暂停后迟到的快捷播放不会重新开播', (tester) async {
    await seedFeed(news: [], playlists: [_playlist(10)]);
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);
    final state = AppState();
    state.queue.setSingle('existing', 1);
    state.markPlaying(true);
    final gate = Completer<List<MusicSong>>();
    final played = <String>[];
    await pumpHome(
      tester,
      state: state,
      mode: mode,
      onOpenBook: (id) async => played.add(id),
      loadPlaylist: (_) => gate.future,
    );
    await tester.tap(find.byKey(const ValueKey('top-picks-play-0')));
    state.markPlaying(false);
    gate.complete([_song(1)]);
    await tester.pump();
    expect(played, isEmpty);
    expect(state.queue.current?.bookId, 'existing');
  });

  for (final replace in [true, false]) {
    testWidgets('快捷播放先播首批，后续分页${replace ? '不写入新队列' : '去重并保留当前曲目'}', (tester) async {
      await seedFeed(news: [], playlists: [_playlist(10)]);
      final mode = ModeController(AppMode.music);
      addTearDown(mode.dispose);
      final state = AppState();
      final gate = Completer<List<MusicSong>>();
      final played = <String>[];
      final offsets = <int>[];
      await pumpHome(
        tester,
        state: state,
        mode: mode,
        onOpenBook: (id) async => played.add(id),
        loadPlaylist: (_) async => [_song(1), _song(2)],
        loadPlaylistPage: (_, offset) {
          offsets.add(offset);
          return gate.future;
        },
      );
      await tester.tap(find.byKey(const ValueKey('top-picks-play-0')));
      await tester.pump();
      expect(played, [musicBook(_song(1)).id]);
      expect(state.queue.length, 2);
      if (replace) {
        state.queue.setSingle('new-selection', 1);
      } else {
        state.queue.commitTo(state.queue.items.last);
      }
      gate.complete(MusicSongPage([_song(2), _song(3)], nextOffset: 20, hasMore: false));
      await tester.pump();
      expect(offsets, [2]);
      expect(state.queue.current?.bookId, replace ? 'new-selection' : musicBook(_song(2)).id);
      expect(state.queue.length, replace ? 1 : 3);
      expect(played, hasLength(1));
    });
  }

  testWidgets('账号 / Replay 按钮调用回调，大标题随滚动淡出、不鬼影', (tester) async {
    await seedFeed(
      news: <MusicSong>[_song(1)],
      playlists: <MusicPlaylist>[_playlist(10)],
    );
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);
    final state = AppState();
    var account = 0;
    var replay = 0;
    await pumpHome(
      tester,
      state: state,
      mode: mode,
      onOpenAccount: () => account++,
      onOpenReplay: () => replay++,
    );

    final accountBtn = find.byKey(const ValueKey<String>('home-account-btn'));
    final replayBtn = find.byKey(const ValueKey<String>('home-replay-btn'));
    expect(accountBtn, findsOneWidget);
    expect(replayBtn, findsOneWidget);
    expect(tester.getSize(replayBtn).width, greaterThanOrEqualTo(56));
    await tester.tap(accountBtn);
    await tester.pump();
    expect(account, 1);
    await tester.tap(replayBtn);
    await tester.pump();
    expect(replay, 1);

    // 起始态：大标题满不透明，顶栏还没有「首页」小标题。
    final titleKey = const ValueKey<String>('home-large-title');
    Opacity titleAtRest() => tester.widget<Opacity>(
      find.ancestor(
        of: find.byKey(titleKey),
        matching: find.byType(Opacity),
      ),
    );
    expect(titleAtRest().opacity, closeTo(1.0, 0.001));
    expect(find.descendant(
      of: find.byKey(const ValueKey<String>('home-top-bar')),
      matching: find.text('首页'),
    ), findsNothing);

    // 滚过折叠距离：大标题应淡出，顶栏小标题出现。
    final scrollable = find.byType(CustomScrollView);
    await tester.drag(scrollable, const Offset(0, -140));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(titleAtRest().opacity, lessThan(0.5));
    final bar = find.byKey(const ValueKey<String>('home-top-bar'));
    expect(find.descendant(
      of: bar,
      matching: find.text('首页'),
    ), findsOneWidget);

    // 上滑折叠后：两个按钮仍在顶栏内且可点，不会随列表滚入遮罩消失。
    expect(find.descendant(of: bar, matching: accountBtn), findsOneWidget);
    expect(find.descendant(of: bar, matching: replayBtn), findsOneWidget);
    await tester.tap(accountBtn);
    await tester.pump();
    expect(account, 2);
    await tester.tap(replayBtn);
    await tester.pump();
    expect(replay, 2);

    // 中段折叠态不允许大小两个「首页」同时可见（大标题与折叠小标题错开）。
    // 拖回折叠中段：大标题 opacity 与折叠标题 presence 不应重叠。
    await tester.drag(scrollable, const Offset(0, 130));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final p = tester.widget<Opacity>(
      find.ancestor(
        of: find.byKey(titleKey),
        matching: find.byType(Opacity),
      ),
    ).opacity;
    final small = find.descendant(
      of: find.byKey(const ValueKey<String>('home-top-bar')),
      matching: find.text('首页'),
    );
    expect(p > 0 && small.evaluate().isNotEmpty, isFalse,
        reason: '中段折叠态不能同时看到大标题和折叠小标题');
  });

  testWidgets('iOS 下拉刷新存在，Material RefreshIndicator 不再出现', (tester) async {
    await seedFeed(
      news: <MusicSong>[_song(1)],
      playlists: <MusicPlaylist>[_playlist(10)],
    );
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);
    await pumpHome(tester, state: AppState(), mode: mode);

    // CupertinoSliverRefreshControl 是 sliver，find.byType 在某些 Flutter 版本
    // 对纯 sliver widget 的 Element 匹配不到；直接读 CustomScrollView.slivers。
    final scrolls = tester.widgetList<CustomScrollView>(
      find.byType(CustomScrollView),
    );
    final hasIosRefresh = scrolls.any(
      (s) => s.slivers.any(
        (sliver) =>
            sliver is CupertinoSliverRefreshControl ||
            // 首页把刷新控件包进 SliverPadding 让开状态栏（P1-7），
            // 与发现页同一结构。
            (sliver is SliverPadding &&
                sliver.child is CupertinoSliverRefreshControl),
      ),
    );
    expect(hasIosRefresh, isTrue, reason: '音乐首页必须使用 iOS 原生下拉刷新');
    expect(find.byType(RefreshIndicator), findsNothing);
  });

  testWidgets('500 首推荐只准备首屏卡片和 40 首兜底队列', (tester) async {
    final songs = List.generate(500, _CountedSong.new);
    await seedFeed(news: songs, playlists: []);
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);
    final state = AppState();
    await pumpHome(tester, state: state, mode: mode);
    expect(state.musicSeed, hasLength(AppState.musicSeedMax));
    expect(songs.where((s) => s.subtitles > 0), hasLength(3));
    expect(songs.where((s) => s.playbackIds > 0), hasLength(AppState.musicSeedMax));
    await tester.drag(find.byType(SnapRow), const Offset(-560, 0));
    await tester.pumpAndSettle();
    expect(songs[5].subtitles, greaterThan(0));
    expect(songs.last.playbackIds, 0);
  });

  testWidgets('纵向预载的每排封面限制横向预取，横滑后仍会加载后续卡片', (tester) async {
    await seedFeed(
      news: List.generate(30, _song),
      playlists: const [],
    );
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);
    await pumpHome(tester, state: AppState(), mode: mode);
    final row = find.byType(SnapRow).first;
    final covers = find.descendant(of: row, matching: find.byType(CachedNetworkImage));
    expect(covers, findsNWidgets(3));
    for (final image in tester.widgetList<CachedNetworkImage>(covers)) {
      expect(image.fadeOutDuration, image.fadeInDuration);
    }
    expect(find.text('测试歌曲 5'), findsNothing);
    await tester.drag(row, const Offset(-560, 0));
    await tester.pumpAndSettle();
    expect(find.text('测试歌曲 5'), findsOneWidget);
  });

  testWidgets('单曲卡长按弹出 iOS 菜单，按下时缩放到 0.96', (tester) async {
    await seedFeed(
      news: <MusicSong>[_song(7)],
      playlists: <MusicPlaylist>[_playlist(10)],
    );
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);
    final state = AppState();
    await pumpHome(tester, state: state, mode: mode);

    final card = find.text('测试歌曲 7');
    expect(card, findsOneWidget);

    // 按住不松：AnimatedScale 抵达 0.96。
    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 150));
    final scales = tester.widgetList<AnimatedScale>(find.byType(AnimatedScale));
    expect(scales.any((s) => s.scale == 0.96), isTrue);
    await gesture.up();
    await tester.pump();

    // 长按：菜单出现并含三条动作（上下文菜单在 Navigator 路由里）。
    await tester.longPress(card);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey<String>('ios-context-menu')), findsOneWidget);
    expect(find.text('下一首播放'), findsOneWidget);
    expect(find.text('添加到队列末尾'), findsOneWidget);
    expect(find.text('收藏'), findsOneWidget);
  });

  testWidgets('当前播放曲目显示 PlayingCoverOverlay', (tester) async {
    await seedFeed(
      news: <MusicSong>[_song(5)],
      playlists: <MusicPlaylist>[_playlist(10)],
    );
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);
    final state = AppState();
    // 把这首歌设为当前播放并 adopt 到库里，卡才能判定 isActive。
    final book = musicBook(_song(5));
    state.adoptMany(<BookAudio>[book]);
    state.setBook(book.id);
    state.playing = true;
    await pumpHome(tester, state: state, mode: mode);

    expect(
      find.byKey(const ValueKey<String>('active-equalizer-bars')),
      findsOneWidget,
      reason: '活跃曲目封面应叠加播放波形',
    );
  });
}
