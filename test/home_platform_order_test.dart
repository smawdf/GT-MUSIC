/// 首页推荐源的排序口径：**按平台顺序，把每一家的首页依次完整摆出来**。
///
/// 用户明确否掉了早先那套「把 QQ 的『每日30首』抽去跨平台混排、再用 skip
/// 把它的标题藏起来」的做法。这一组用例钉两件事：
/// 1. QQ 排第 1 且登录态有「每日30首」section 时，首屏独立完整出现「每日30首」，
///    且排在网易云的内容之前；
/// 2. 拖动把网易云排第 1、QQ 排第 2 时，网易云整组（每日推荐 + 歌单）排在
///    QQ「每日30首」之前。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_qq.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/home.dart';
import 'package:gt_listen/ui/snap_row.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

MusicSong _song(int id, MusicPlatform source) => MusicSong(
  id: id,
  name: '${source.label}歌曲 $id',
  artist: '歌手 $id',
  cover: 'https://example.com/cover-$id.jpg',
  seconds: 200,
  source: source,
  rid: '${source.ridPrefix}$id',
);

MusicPlaylist _playlist(int id, MusicPlatform source) => MusicPlaylist(
  id: id,
  name: '${source.label}歌单 $id',
  cover: 'https://example.com/playlist-$id.jpg',
  desc: '一段编辑推荐',
  tag: '华语',
  trackCount: 20,
  source: source,
);

/// 网易云：news + 歌单。
class _FakeNetease implements MusicClient {
  const _FakeNetease(this.newsItems, this.playlistItems);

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

/// QQ 登录态：news() 是空的，「每日30首」只在 sections 里（见 music_qq.dart）。
///
/// 必须真的是 [QqMusicClient] 的子类：`MusicFeed.load` 用 `c is QqMusicClient`
/// 决定要不要调 sections()。
class _FakeQq extends QqMusicClient {
  _FakeQq({
    required this.sectionList,
    required this.playlistItems,
  });

  final List<MusicSection> sectionList;
  final List<MusicPlaylist> playlistItems;

  @override
  Future<List<MusicSong>> news() async => const <MusicSong>[];

  @override
  Future<List<MusicPlaylist>> playlists({String? cat}) async => playlistItems;

  @override
  Future<List<MusicPlaylist>> toplists() async => const <MusicPlaylist>[];

  @override
  Future<List<MusicSection>> sections() async => sectionList;

  @override
  Future<List<MusicSong>> songs(MusicPlaylist playlist) async =>
      const <MusicSong>[];

  @override
  Future<List<MusicSong>> songsPage(
    MusicPlaylist playlist, {
    required int offset,
    int limit = 50,
    String order = 'hot',
  }) async => const <MusicSong>[];
}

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

  /// 网易云那份：一条每日推荐 + 一张歌单。
  Future<void> seedNetease() async {
    await MusicFeed.load(
      platform: MusicPlatform.netease,
      client: _FakeNetease(
        <MusicSong>[_song(1, MusicPlatform.netease)],
        <MusicPlaylist>[_playlist(10, MusicPlatform.netease)],
      ),
    );
  }

  /// QQ 登录态那份：**news 为空**，「每日30首」「猜你想听」各一段 + 一张歌单。
  Future<void> seedQq() async {
    await MusicFeed.load(
      platform: MusicPlatform.qq,
      client: _FakeQq(
        sectionList: <MusicSection>[
          MusicSection(
            title: '每日30首',
            songs: <MusicSong>[
              for (var i = 0; i < 30; i++) _song(100 + i, MusicPlatform.qq),
            ],
          ),
          MusicSection(
            title: '猜你想听',
            songs: <MusicSong>[_song(200, MusicPlatform.qq)],
          ),
        ],
        playlistItems: <MusicPlaylist>[_playlist(20, MusicPlatform.qq)],
      ),
    );
  }

  Future<void> pumpHome(
    WidgetTester tester, {
    required AppState state,
    required ModeController mode,
    List<String> order = const <String>['qq', 'wy'],
    void Function(List<MusicSong> songs)? onOpenDaily,
    Future<MusicFeed> Function(MusicPlatform, String?)? loadFeed,
    double height = 2600,
  }) async {
    tester.view.devicePixelRatio = 1;
    // 高视口：所有板块都在同一屏构建，方便比较纵向顺序。
    tester.view.physicalSize = Size(390, height);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    state.homeRecEnabledIds = order;
    state.homeRecOrderIds = order;
    await tester.pumpWidget(
      _wrap(
        HomeView(
          state: state,
          palette: CoverPalette.fallback,
          onOpenBook: (id) async {},
          onOpenLibrary: () {},
          onOpenSearch: () {},
          onOpenDaily: onOpenDaily,
          loadFeed: loadFeed,
        ),
        mode: mode,
      ),
    );
    // _ensureMusic 是异步的：读盘 + 命中缓存 + setState。
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  double topOf(WidgetTester tester, Finder finder) =>
      tester.getTopLeft(finder).dy;

  testWidgets('拖动时晚到的源不挪动已有分区，停稳后追加，回顶再按优先级合并', (tester) async {
    await seedNetease();
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);
    final qq = Completer<MusicFeed>();
    final kg = Completer<MusicFeed>();
    final calls = <MusicPlatform>[];
    await pumpHome(
      tester,
      state: AppState(),
      mode: mode,
      height: 480,
      order: ['qq', 'wy', 'kg'],
      loadFeed: (source, _) {
        calls.add(source);
        return source == MusicPlatform.qq ? qq.future : kg.future;
      },
    );
    expect(calls, [MusicPlatform.qq, MusicPlatform.kugou]);
    final wyPicks = find.byKey(const ValueKey('home-top-picks-wy'));
    final qqPicks = find.byKey(const ValueKey('home-top-picks-qq'));
    final list = find.byKey(const PageStorageKey('view-home-music'));
    final controller = tester.widget<CustomScrollView>(list).controller!;
    final finger = await tester.startGesture(const Offset(240, 370));
    await finger.moveBy(const Offset(0, -100));
    await finger.moveBy(const Offset(0, -50));
    await tester.pump();
    expect(controller.offset, greaterThan(0));
    final anchor = topOf(tester, wyPicks);
    qq.complete(MusicFeed(
      platform: MusicPlatform.qq,
      playlists: [_playlist(20, MusicPlatform.qq)],
    ));
    kg.complete(MusicFeed(
      platform: MusicPlatform.kugou,
      news: [_song(30, MusicPlatform.kugou)],
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(topOf(tester, wyPicks), anchor);
    expect(qqPicks, findsNothing);
    final kgTitle = find.text('酷狗 · 每日推荐', skipOffstage: false);
    expect(kgTitle, findsNothing);
    await finger.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(topOf(tester, wyPicks), anchor);
    expect(qqPicks, findsNothing);
    expect(controller.position.isScrollingNotifier.value, isFalse);
    expect(kgTitle, findsOneWidget);
    final showNew = find.text('有新推荐，回到顶部查看');
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();
    await tester.ensureVisible(showNew);
    await tester.tap(showNew);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(controller.offset, 0);
    expect(showNew, findsNothing);
    expect(qqPicks, findsOneWidget);
    expect(wyPicks, findsNothing);
    expect(calls, hasLength(2));
  });

  testWidgets('QQ 排第 1：主页首屏独立完整出现「每日30首」，且早于网易云内容', (tester) async {
    await seedNetease();
    await seedQq();
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);

    await pumpHome(tester, state: AppState(), mode: mode);

    // 标题在多平台下带平台标识，但「每日30首」四个字必须清晰可见、绝不被跳过。
    final qqDaily = find.text('QQ音乐 · 每日30首');
    expect(qqDaily, findsOneWidget, reason: 'QQ 的每日30首必须独立成段出现');

    // 整段 30 首都在这一排里（不截断、不改写成混排）。
    expect(
      tester.widgetList<SnapRow>(find.byType(SnapRow)).any(
        (row) => row.itemCount == 30,
      ),
      isTrue,
      reason: '「每日30首」必须整段 30 首完整出，不能只挑几首混排',
    );
    // 之后接着是 QQ 自己的「猜你想听」，证明 sections 是按原顺序整组输出。
    expect(find.text('QQ音乐 · 猜你想听'), findsOneWidget);

    final wyDaily = find.text('网易云 · 每日推荐');
    expect(wyDaily, findsOneWidget);

    expect(
      topOf(tester, qqDaily),
      lessThan(topOf(tester, wyDaily)),
      reason: 'QQ 排第一时，它的「每日30首」必须排在网易云「每日推荐」之前',
    );
    // QQ 的歌单货架也属于 QQ 这一组，同样在网易云之前。
    final qqPicks = find.byKey(const ValueKey<String>('home-top-picks-qq'));
    expect(qqPicks, findsOneWidget);
    expect(
      topOf(tester, qqPicks),
      lessThan(topOf(tester, wyDaily)),
      reason: '第一家的完整首页（含歌单货架）都要排在第二家之前',
    );
    // 混排的旧标题不复存在（来源药丸里的「QQ音乐优先 · 2源」不算）。
    expect(find.text('每日推荐 · QQ音乐优先'), findsNothing);
  });

  testWidgets('拖动把网易云排第 1、QQ 排第 2：网易云整组排在 QQ「每日30首」之前', (tester) async {
    await seedNetease();
    await seedQq();
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);

    await pumpHome(
      tester,
      state: AppState(),
      mode: mode,
      order: const <String>['wy', 'qq'],
    );

    final wyDaily = find.text('网易云 · 每日推荐');
    final wyPicks = find.byKey(const ValueKey<String>('home-top-picks-wy'));
    final qqDaily = find.text('QQ音乐 · 每日30首');
    final qqPicks = find.byKey(const ValueKey<String>('home-top-picks-qq'));

    expect(wyDaily, findsOneWidget);
    expect(wyPicks, findsOneWidget);
    expect(qqDaily, findsOneWidget);

    // 网易云整组（每日推荐 + 歌单）都在 QQ 的「每日30首」之前。
    expect(topOf(tester, wyDaily), lessThan(topOf(tester, wyPicks)));
    expect(topOf(tester, wyPicks), lessThan(topOf(tester, qqDaily)));

    // QQ 是第二家：歌单货架退成「热门歌单」，不再抢「为你精选」的位置。
    expect(qqPicks, findsNothing);
    expect(find.text('QQ音乐 · 热门歌单'), findsOneWidget);
    expect(
      topOf(tester, qqDaily),
      lessThan(topOf(tester, find.text('QQ音乐 · 热门歌单'))),
    );
  });

  testWidgets('每个平台的「查看全部」只看这一家的每日列表，不跨平台混排', (tester) async {
    await seedNetease();
    await seedQq();
    final mode = ModeController(AppMode.music);
    addTearDown(mode.dispose);

    List<MusicSong>? opened;
    await pumpHome(
      tester,
      state: AppState(),
      mode: mode,
      order: const <String>['wy', 'qq'],
      onOpenDaily: (songs) => opened = songs,
    );

    // QQ 登录态没有 news()，所以整页只有网易云那一条「每日推荐」，也只有一个
    // 「查看全部」入口。
    final more = find.text('查看全部 ›');
    expect(more, findsOneWidget);
    await tester.tap(more);
    await tester.pump();

    expect(opened, isNotNull);
    expect(opened!.length, 1);
    expect(opened!.single.source, MusicPlatform.netease);
  });
}
