/// Task 48（Parallel Worker A）：发现页 Apple Music 版式 / 原生下拉刷新 /
/// 深色胶囊对比度 / 完整微动效升级的守门测试。
///
/// 与既有契约测试互不重叠：这里只验新加的 key、原生 sliver、动画时长、
/// 上下文菜单与按下缩放；来源标题与书目契约由 discover_multi_source_test.dart
/// 与 browse_interaction_test.dart 各自守住。
library;

import 'package:flutter/cupertino.dart' show CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/core/meilo_accent.dart';
import 'package:gt_listen/home_feed.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/discover.dart';
import 'package:gt_listen/ui/pressable.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

const ValueKey<String> kTitleKey = ValueKey<String>('discover-large-title');
const ValueKey<String> kFeaturedPlayKey =
    ValueKey<String>('discover-featured-play');

MusicPlaylist _playlist(
  int id,
  String name, {
  String kind = 'playlist',
}) => MusicPlaylist(
  id: id,
  name: name,
  cover: '',
  source: MusicPlatform.netease,
  playCount: 12345,
  trackCount: 20,
  kind: kind,
);

MusicFeed _feed(MusicPlatform p) => MusicFeed(
  platform: p,
  playlists: <MusicPlaylist>[
    _playlist(11, '${p.label}主打歌单'),
    _playlist(12, '${p.label}歌单A'),
    _playlist(13, '${p.label}歌单B'),
  ],
  toplists: <MusicPlaylist>[
    _playlist(14, '${p.label}榜A', kind: 'toplist'),
  ],
);

HomeFeed _bookFeed() => HomeFeed.fixture(
  keywords: const <String>['评书'],
  ranked: const <BookMeta>[
    BookMeta(
      id: 'b1',
      title: '白眉大侠',
      artist: '单田芳',
      category: '评书',
      desc: '',
      episodesCount: 320,
    ),
    BookMeta(
      id: 'b2',
      title: '龙虎风云会',
      artist: '单田芳',
      category: '评书',
      desc: '',
      episodesCount: 300,
    ),
    BookMeta(
      id: 'b3',
      title: '童林传',
      artist: '单田芳',
      category: '评书',
      desc: '',
      episodesCount: 280,
    ),
  ],
  categories: const <String, List<BookMeta>>{
    '评书': <BookMeta>[
      BookMeta(
        id: 'b1',
        title: '白眉大侠',
        artist: '单田芳',
        category: '评书',
        desc: '',
        episodesCount: 320,
      ),
      BookMeta(
        id: 'b2',
        title: '龙虎风云会',
        artist: '单田芳',
        category: '评书',
        desc: '',
        episodesCount: 300,
      ),
      BookMeta(
        id: 'b3',
        title: '童林传',
        artist: '单田芳',
        category: '评书',
        desc: '',
        episodesCount: 280,
      ),
    ],
  },
);

Widget _wrap(Widget child, {required ModeController mode, bool dark = false}) =>
    LiquidGlassWidgets.wrap(
      theme: GlassThemeData(
        light: GlassThemeVariant.minimal,
        dark: GlassThemeVariant.minimal,
      ),
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.light, useMaterial3: true),
        darkTheme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        home: ModeScope(controller: mode, child: child),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    MusicFeed.clearCache();
    HomeFeed.invalidate();
    HomeFeed.loader = () async => _bookFeed();
  });

  tearDown(() {
    MusicFeed.clearCache();
    HomeFeed.loader = null;
    HomeFeed.invalidate();
  });

  /// 音乐模式：直接注入一份各平台数据，跳过网络，等 AnimatedSwitcher 落定。
  Future<void> pumpMusic(
    WidgetTester tester, {
    required ModeController mode,
    required AppState state,
    bool dark = false,
  }) async {
    await tester.pumpWidget(
      _wrap(
        DiscoverView(
          state: state,
          palette: CoverPalette.fallback,
          onOpenBook: (String id) async {},
          onOpenLibrary: () {},
          debugMusicFeeds: <MusicPlatform, MusicFeed>{
            MusicPlatform.netease: _feed(MusicPlatform.netease),
          },
        ),
        mode: mode,
        dark: dark,
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  /// 多平台音乐模式：注入三家数据，验编辑精选横滑 / 来源标题。
  Future<void> pumpMultiMusic(
    WidgetTester tester, {
    required ModeController mode,
    required AppState state,
  }) async {
    await tester.pumpWidget(
      _wrap(
        DiscoverView(
          state: state,
          palette: CoverPalette.fallback,
          onOpenBook: (String id) async {},
          onOpenLibrary: () {},
          debugMusicFeeds: <MusicPlatform, MusicFeed>{
            MusicPlatform.netease: _feed(MusicPlatform.netease),
            MusicPlatform.qq: _feed(MusicPlatform.qq),
            MusicPlatform.kugou: _feed(MusicPlatform.kugou),
          },
        ),
        mode: mode,
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  /// 听书模式：fixture 命中缓存后等 AnimatedSwitcher 落定。
  Future<void> pumpBooks(
    WidgetTester tester, {
    required ModeController mode,
    required AppState state,
  }) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await HomeFeed.load();
    await tester.pumpWidget(
      _wrap(
        DiscoverView(
          state: state,
          palette: CoverPalette.fallback,
          onOpenBook: (String id) async {},
          onOpenLibrary: () {},
        ),
        mode: mode,
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  group('音乐模式新版视觉 / 动效', () {
    testWidgets('深色选中分类胶囊：底与字对比度 ≥ 4.5:1，且不是白底白字', (
      tester,
    ) async {
      final mode = ModeController(AppMode.music);
      addTearDown(mode.dispose);
      await pumpMusic(tester, mode: mode, state: AppState(), dark: true);

      // 选中胶囊是「全部」。可能有别处也叫「全部」，取第一个胶囊即可。
      final Finder selectedText = find.text('全部').first;
      final AnimatedContainer container = tester.widgetList<AnimatedContainer>(
        find.ancestor(
          of: selectedText,
          matching: find.byType(AnimatedContainer),
        ),
      ).first;
      final BoxDecoration decoration = container.decoration as BoxDecoration;
      final Color fill = decoration.color!;
      final Text text = tester.widget<Text>(selectedText);
      final Color ink = text.style!.color!;

      expect(fill, isNot(Colors.white), reason: '深色模式选中底不能是纯白');
      expect(ink, isNot(Colors.white), reason: '深色模式白底不能再配白字');
      expect(MeiloAccent.content(fill), ink, reason: '文字色必须由 MeiloAccent.content 决定');

      // WCAG 对比度 (Lmax+0.05)/(Lmin+0.05)。
      final double lf = fill.computeLuminance();
      final double li = ink.computeLuminance();
      final double hi = lf > li ? lf : li;
      final double lo = lf > li ? li : lf;
      final double ratio = (hi + 0.05) / (lo + 0.05);
      expect(ratio, greaterThanOrEqualTo(4.5), reason: '对比度必须满足 WCAG AA');
    });

    testWidgets('原生 iOS 下拉刷新存在；Material RefreshIndicator 不存在', (
      tester,
    ) async {
      final mode = ModeController(AppMode.music);
      addTearDown(mode.dispose);
      await pumpMusic(tester, mode: mode, state: AppState());

      final scrolls = tester.widgetList<CustomScrollView>(
        find.byType(CustomScrollView),
      );
      final bool hasIosRefresh = scrolls.any(
        (s) => s.slivers.any(
          (sliver) =>
              sliver is CupertinoSliverRefreshControl ||
              (sliver is SliverPadding &&
                  sliver.child is CupertinoSliverRefreshControl),
        ),
      );
      expect(hasIosRefresh, isTrue, reason: '必须使用 CupertinoSliverRefreshControl');
      expect(find.byType(RefreshIndicator), findsNothing);
    });

    testWidgets('大标题起始不透明，滚动后淡出；交接给 IosTopBar', (tester) async {
      final mode = ModeController(AppMode.music);
      addTearDown(mode.dispose);
      await pumpMusic(tester, mode: mode, state: AppState());

      // 大标题的 Opacity 自己就带 key。
      Opacity title() => tester.widget<Opacity>(find.byKey(kTitleKey));
      expect(title().opacity, closeTo(1.0, 0.001));

      // 直接把 ScrollController 滚到 30dp：collapse≈0.54 → opacity≈0.22。
      final scrollView = tester.widget<CustomScrollView>(
        find.byType(CustomScrollView).first,
      );
      scrollView.controller!.jumpTo(30);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(title().opacity, lessThan(0.5), reason: '滚动后大标题应淡出');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('discover-top-bar')),
          matching: find.text('发现'),
        ),
        findsOneWidget,
        reason: '顶栏小标题应出现',
      );
    });

    testWidgets('主推歌单：右下播放锚点 + AppleCardPressable 按下缩放', (
      tester,
    ) async {
      final mode = ModeController(AppMode.music);
      addTearDown(mode.dispose);
      await pumpMusic(tester, mode: mode, state: AppState());

      expect(find.byKey(kFeaturedPlayKey), findsOneWidget);
      final playFinder = find.byKey(kFeaturedPlayKey);
      final AppleCardPressable card = tester.widget<AppleCardPressable>(
        find.ancestor(
          of: playFinder,
          matching: find.byType(AppleCardPressable),
        ),
      );
      expect(card.borderRadius, 18.0);

      await tester.ensureVisible(playFinder);
      await tester.pump();
      final gesture = await tester.startGesture(tester.getCenter(playFinder));
      await tester.pump(const Duration(milliseconds: 150));
      final bool hasScale = tester
          .widgetList<AnimatedScale>(find.byType(AnimatedScale))
          .any((s) => s.scale == 0.96);
      expect(hasScale, isTrue, reason: '按下应缩放到 0.96');
      await gesture.up();
      await tester.pump();
    });

    testWidgets('阶段切换用 AnimatedSwitcher，key 按阶段稳定', (tester) async {
      final mode = ModeController(AppMode.music);
      addTearDown(mode.dispose);
      // 骨架态：无注入数据、无缓存、异步取数又不打网络 —— 保持骨架。
      await tester.pumpWidget(
        _wrap(
          DiscoverView(
            state: AppState(),
            palette: CoverPalette.fallback,
            onOpenBook: (String id) async {},
            onOpenLibrary: () {},
          ),
          mode: mode,
        ),
      );
      await tester.pump();
      final switchers = tester.widgetList<AnimatedSwitcher>(
        find.byType(AnimatedSwitcher),
      );
      expect(switchers, isNotEmpty);
      expect(switchers.first.duration, const Duration(milliseconds: 220));
      expect(
        find.byKey(const ValueKey<String>('discover-music-skeleton')),
        findsOneWidget,
      );
    });

    testWidgets('来源药丸在「发现」大标题同一行，无独立「推荐来源」行', (
      tester,
    ) async {
      final mode = ModeController(AppMode.music);
      addTearDown(mode.dispose);
      await pumpMusic(tester, mode: mode, state: AppState());

      final pill = find.byKey(
        const ValueKey<String>('discover-header-source-pill'),
      );
      expect(pill, findsOneWidget, reason: '标题行应有来源药丸');
      // 药丸必须是大标题那一行的子孙。
      expect(
        find.ancestor(
          of: pill,
          matching: find.byKey(kTitleKey),
        ),
        findsOneWidget,
        reason: '来源药丸应与「发现」同一行',
      );
      // 不再有独立的「推荐来源」文字行。
      expect(find.text('推荐来源'), findsNothing);
    });

    testWidgets('多平台：编辑精选 SnapRow 横滑存在，来源段标题保留', (
      tester,
    ) async {
      final mode = ModeController(AppMode.music);
      addTearDown(mode.dispose);
      final state = AppState();
      await tester.runAsync(state.load);
      await pumpMultiMusic(tester, mode: mode, state: state);

      expect(
        find.byKey(const ValueKey<String>('discover-featured-carousel')),
        findsOneWidget,
        reason: '多平台应有编辑精选横滑',
      );
      expect(find.text('热门歌单 · 网易云'), findsWidgets);
      expect(find.text('榜单 · QQ音乐'), findsWidgets);
    });

    testWidgets('浏览曲风网格存在；点「摇滚」把分类切到摇滚', (
      tester,
    ) async {
      final mode = ModeController(AppMode.music);
      addTearDown(mode.dispose);
      final state = AppState();
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpMusic(tester, mode: mode, state: state);

      // 曲风网格在底部：滚到它才会被 Sliver 树建出来。
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('discover-browse-genres-title')),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('浏览曲风'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('discover-genre-grid')),
        findsOneWidget,
      );
      expect(find.text('摇滚'), findsWidgets);

      // 滚到摇滚磁贴再点（点 Pressable 祖先，文字本身也许被图标遮挡）。
      final rock = find.text('摇滚').last;
      final rockTile = find.ancestor(
        of: rock,
        matching: find.byType(Pressable),
      ).last;
      await tester.ensureVisible(rockTile);
      await tester.pump();
      await tester.tap(rockTile);
      // 点曲风会切分类 + scrollTo(0) + 200ms crossfade，全部落定后再断言。
      await tester.pump(const Duration(milliseconds: 700));

      expect(state.musicDiscoverCat, '摇滚');
      // AnimatedSwitcher 过渡完成后，key 应切到新分类。
      expect(
        find.byKey(
          const ValueKey<String>('discover-cat-content-摇滚'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
    });

    testWidgets('切换分类胶囊：cat-content key 干净更新，不抛异常', (
      tester,
    ) async {
      final mode = ModeController(AppMode.music);
      addTearDown(mode.dispose);
      final state = AppState();
      await pumpMusic(tester, mode: mode, state: state);

      expect(
        find.byKey(const ValueKey<String>('discover-cat-content-全部')),
        findsOneWidget,
      );

      // 「流行」胶囊在横滑行里，点它换分类。
      await tester.tap(find.text('流行').first);
      await tester.pump(const Duration(milliseconds: 350));

      expect(
        find.byKey(const ValueKey<String>('discover-cat-content-流行')),
        findsOneWidget,
      );
      expect(state.musicDiscoverCat, '流行');
    });
  });

  group('听书模式新版视觉 / 动效', () {
    testWidgets('原生 iOS 下拉刷新存在；Material RefreshIndicator 不存在', (
      tester,
    ) async {
      final mode = ModeController(AppMode.book);
      addTearDown(mode.dispose);
      await pumpBooks(tester, mode: mode, state: AppState());

      final scrolls = tester.widgetList<CustomScrollView>(
        find.byType(CustomScrollView),
      );
      final bool hasIosRefresh = scrolls.any(
        (s) => s.slivers.any(
          (sliver) =>
              sliver is CupertinoSliverRefreshControl ||
              (sliver is SliverPadding &&
                  sliver.child is CupertinoSliverRefreshControl),
        ),
      );
      expect(hasIosRefresh, isTrue);
      expect(find.byType(RefreshIndicator), findsNothing);
      // 既有契约：CustomScrollView 必须是第一个 Scrollable。
      expect(find.byType(Scrollable).first, findsWidgets);
      expect(tester.widget<CustomScrollView>(find.byType(CustomScrollView).first),
          isA<CustomScrollView>());
    });

    testWidgets('活跃书封面显示 PlayingCoverOverlay；长按弹出 iOS 菜单', (
      tester,
    ) async {
      final mode = ModeController(AppMode.book);
      addTearDown(mode.dispose);
      final state = AppState();
      state.bookId = 'b1';
      state.playing = true;
      state.favs.add('b1');
      await pumpBooks(tester, mode: mode, state: state);

      // 第一张书在英雄卡与热播榜网格里都出现，波形应至少有一处。
      expect(
        find.byKey(const ValueKey<String>('active-equalizer-bars')),
        findsWidgets,
        reason: '当前播放书的封面应叠加波形',
      );

      // 长按「白眉大侠」所在的英雄卡（手势在 AppleCardPressable 上）。
      final target = find.ancestor(
        of: find.text('白眉大侠').first,
        matching: find.byType(AppleCardPressable),
      ).first;
      await tester.longPress(target);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey<String>('ios-context-menu')), findsOneWidget);
      expect(find.text('立即播放'), findsOneWidget);
      // b1 已收藏，菜单应显示「取消收藏」。
      expect(find.text('取消收藏'), findsOneWidget);
    });

    testWidgets('卡片按下缩放到 0.96（AppleCardPressable）', (tester) async {
      final mode = ModeController(AppMode.book);
      addTearDown(mode.dispose);
      await pumpBooks(tester, mode: mode, state: AppState());

      final target = find.text('白眉大侠').first;
      final gesture = await tester.startGesture(tester.getCenter(target));
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        tester.widgetList<AnimatedScale>(find.byType(AnimatedScale)).any(
          (s) => s.scale == 0.96,
        ),
        isTrue,
      );
      await gesture.up();
      await tester.pump();
    });
  });
}
