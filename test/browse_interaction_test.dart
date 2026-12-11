import 'dart:io';

import 'package:gt_listen/ui/ios/app_icons.dart';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:gt_listen/home_feed.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/discover.dart';
import 'package:gt_listen/ui/search.dart';
import 'package:gt_listen/ui/surface.dart';
import 'package:gt_listen/ui/shelf.dart';

class _OfflineHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _MockHttpClient();
}

class _MockHttpClient implements HttpClient {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #openUrl || invocation.memberName == #getUrl) {
      return Future<HttpClientRequest>.error(
        const SocketException('Offline test environment'),
      );
    }
    return super.noSuchMethod(invocation);
  }
}

/// 首页现在全部走源站，测试里用 fixture 顶替网络。
HomeFeed _feed() => HomeFeed.fixture(
  keywords: const ['评书', '相声'],
  ranked: const [
    BookMeta(
      id: 'e1',
      title: '白眉大侠',
      artist: '单田芳',
      category: '评书',
      desc: '',
      episodesCount: 320,
    ),
    BookMeta(
      id: 'e2',
      title: '龙虎风云会',
      artist: '单田芳',
      category: '评书',
      desc: '',
      episodesCount: 320,
    ),
    BookMeta(
      id: 'e3',
      title: '童林传',
      artist: '单田芳',
      category: '评书',
      desc: '',
      episodesCount: 300,
    ),
    BookMeta(
      id: 'e4',
      title: '铁伞怪侠',
      artist: '单田芳',
      category: '评书',
      desc: '',
      episodesCount: 160,
    ),
    BookMeta(
      id: 'e5',
      title: '郭德纲单口相声全集',
      artist: '郭德纲',
      category: '相声',
      desc: '',
      episodesCount: 120,
    ),
  ],
  categories: const {
    '评书': [
      BookMeta(
        id: 'e1',
        title: '白眉大侠',
        artist: '单田芳',
        category: '评书',
        desc: '',
        episodesCount: 320,
      ),
      BookMeta(
        id: 'e2',
        title: '龙虎风云会',
        artist: '单田芳',
        category: '评书',
        desc: '',
        episodesCount: 320,
      ),
      BookMeta(
        id: 'e3',
        title: '童林传',
        artist: '单田芳',
        category: '评书',
        desc: '',
        episodesCount: 300,
      ),
      BookMeta(
        id: 'e4',
        title: '铁伞怪侠',
        artist: '单田芳',
        category: '评书',
        desc: '',
        episodesCount: 160,
      ),
    ],
    '相声': [
      BookMeta(
        id: 'e5',
        title: '郭德纲单口相声全集',
        artist: '郭德纲',
        category: '相声',
        desc: '',
        episodesCount: 120,
      ),
    ],
  },
  artists: const {
    '单田芳': [
      BookMeta(
        id: 'e1',
        title: '白眉大侠',
        artist: '单田芳',
        category: '评书',
        desc: '',
        episodesCount: 320,
      ),
    ],
    '郭德纲': [
      BookMeta(
        id: 'e5',
        title: '郭德纲单口相声全集',
        artist: '郭德纲',
        category: '相声',
        desc: '',
        episodesCount: 120,
      ),
    ],
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _OfflineHttpOverrides();
  // 首页数据在测试里由 fixture 提供；每个用例前后清掉缓存，避免互相污染。
  setUp(() async {
    HomeFeed.loader = () async => _feed();
    HomeFeed.invalidate();
    // 先把首页灌进缓存：搜索页的题材胶囊读的是缓存里的栏目名。
    await HomeFeed.load();
  });
  tearDown(() {
    HomeFeed.loader = null;
    HomeFeed.invalidate();
  });

  group('音频库以源站为准（App 不自带书目）', () {
    test('load 之后库是空的：不再有内置的 15 部假书目', () async {
      final state = AppState();
      await state.load();

      expect(state.dbReady, isFalse);
      expect(state.db, isEmpty);
      expect(state.totalOf('b1'), 0);
      expect(state.totalOf('b5'), 0);
      expect(state.totalEpisodes, 0);
    });

    test('入库之后 totalOf 只认库里的真值', () {
      final state = AppState();
      state.adoptRemote(
        const BookAudio(
          id: 'k101176',
          albumId: 101176,
          title: '白眉大侠',
          artist: '单田芳',
          total: 320,
          cover: '',
          palette: null,
          episodes: [],
        ),
      );
      expect(state.totalOf('k101176'), 320);
      expect(state.totalOf('b5'), 0);
    });
  });

  group('搜索分类与回目检索交互', () {
    testWidgets('题材胶囊把题材名交给源站，列表不再出本地书', (tester) async {
      final state = AppState();
      await tester.runAsync(state.load);

      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            home: Scaffold(
              body: SearchView(
                state: state,
                palette: CoverPalette.fallback,
                onOpenBook: (id) async {},
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 空态：一条结果行都没有（热词条不算结果）。
      expect(find.byType(FlatListRow), findsNothing);

      // 聚焦搜索框后露出快速题材药丸条。
      await tester.tap(find.byType(CupertinoTextField));
      await tester.pumpAndSettle();
      final chips = find.byType(SurfaceChip);
      expect(chips, findsWidgets);
      expect(find.text('全部'), findsOneWidget);

      // 点第二个题材：题材名写进搜索框，结果区不出现任何本地书。
      await tester.tap(chips.at(1), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      final field = tester.widget<CupertinoTextField>(
        find.byType(CupertinoTextField),
      );
      expect(field.controller!.text.isNotEmpty, isTrue);
      expect(find.text('三侠剑'), findsNothing);
      expect(find.text('白眉大侠'), findsNothing);
    });

    testWidgets('空态给现成入口：试试这些 + 按题材，点题材名直接搜', (tester) async {
      final state = AppState();
      await tester.runAsync(state.load);

      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            home: Scaffold(
              body: SearchView(
                state: state,
                palette: CoverPalette.fallback,
                onOpenBook: (id) async {},
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 页标题在页头（原先这里是一个 36px 的空格子）。
      expect(find.text('搜索'), findsOneWidget);
      // 一句话都没输入时不能只剩白纸：历史为空就轮到种子词与题材。
      expect(find.text('试试这些'), findsOneWidget);
      expect(find.text('按题材'), findsOneWidget);
      expect(find.text('单田芳'), findsOneWidget);

      // 12 个顶级栏目一个不漏（顺序与 lib/echo_categories.dart 一致）。
      for (final name in const [
        '有声小说',
        '广播剧',
        '评书',
        '百家讲坛',
        '养生',
        '娱乐',
        '粤语',
        '车载专区',
        '戏曲',
        '相声小品',
        '音乐',
        '儿童',
      ]) {
        // 「评书」这类词同时是源站热词胶囊，所以这里只要求至少出现一次。
        expect(find.text(name), findsWidgets, reason: '题材入口缺「$name」');
      }

      // 点题材名 = 直接把题材名当检索词，进搜索框并触发源站搜索。
      // 题材从一排药丸换成了两列色块（照 MeiloX 的浏览分类），12 块在 800x600
      // 的测试视口里排到第四行，真机 720x1280 也要滑一下才看得见，所以先滚过去。
      await tester.ensureVisible(find.text('车载专区').last);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('车载专区').last);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      final field = tester.widget<CupertinoTextField>(
        find.byType(CupertinoTextField),
      );
      expect(field.controller!.text, '车载专区');
    });

    testWidgets('搜索只走源站：输入库内书名也不列本地结果', (tester) async {
      final state = AppState();
      await tester.runAsync(state.load);

      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            home: Scaffold(
              body: SearchView(
                state: state,
                palette: CoverPalette.fallback,
                onOpenBook: (id) async {},
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final searchField = find.byType(CupertinoTextField);
      expect(searchField, findsOneWidget);

      // 「刘兰芳」在本地库里是《岳飞传》的演播者，但本地结果已下线。
      await tester.enterText(searchField, '刘兰芳');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.text('岳飞传'), findsNothing);
      expect(find.textContaining('刘兰芳 · 199'), findsNothing);

      // 测试环境无网络：应落到未找到/空态文案，而不是本地书。
      expect(find.textContaining('未找到'), findsWidgets);

      await tester.enterText(searchField, '不存在的内容xyz');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.text('岳飞传'), findsNothing);
    });
  });

  group('书库「最近在听」续播与防丢进度保护', () {
    testWidgets('书库展示真实在听进度，点击保护当前正在听的书不被重置至第1回', (tester) async {
      final state = AppState();
      await tester.runAsync(state.load);

      // App 不自带书目：把《白眉大侠》放进运行时库，模拟用户从源站点开了这本
      state.db['b1'] = BookAudio(
        id: 'b1',
        albumId: 101176,
        title: '白眉大侠',
        artist: '单田芳',
        total: 320,
        cover: '',
        palette: null,
        episodes: List<Episode>.generate(
          320,
          (i) => Episode(
            index: i + 1,
            rid: '580137:${i + 1}',
            name: '白眉大侠${(i + 1).toString().padLeft(4, '0')}',
            duration: 1500,
          ),
        ),
      );
      state.dbReady = true;
      // 收藏也不再预置：模拟用户点过 ❤️
      state.favs.add('b1');

      // 模拟用户听书至第25回、12分钟
      state.bookId = 'b1';
      state.epIndex = 25;
      state.position = const Duration(minutes: 12, seconds: 30);
      state.duration = const Duration(minutes: 28, seconds: 40);
      state.playing = true;
      // 历史是听过的书才会有的记录
      state.touchHistory();

      bool openBookCalled = false;
      var resumeCalled = false;

      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            home: Scaffold(
              body: ShelfView(
                state: state,
                palette: CoverPalette.fallback,
                onOpenBook: (id) async {
                  openBookCalled = true;
                },
                onResumeCurrent: () => resumeCalled = true,
                onOpenDiscover: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 1. 书库默认落在「历史」：展示真实的断点回目
      expect(find.text('听到：白眉大侠0025 · 12:30'), findsOneWidget);
      // 产品要求：历史是纯列表行，不放播放按钮、不放进度条。
      expect(find.bySemanticsLabel('恢复收听 白眉大侠'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      // 2. 切到「收藏」：收藏的书带真实回数角标（与播放页同一份 favs）
      await tester.tap(find.textContaining('收藏 ('));
      await tester.pump();
      expect(find.text('第25回'), findsWidgets);

      // 3. 切回「历史」，下一段要点在听中的那一行
      await tester.tap(find.textContaining('历史 ('));
      await tester.pump();

      // 3. 点击在听中的那一行续播
      await tester.tap(find.text('听到：白眉大侠0025 · 12:30'));
      await tester.pump();

      // 关键断言：点击在听中的书，严禁调用 onOpenBook 触发 switchBook(ep: 1) 重开！
      expect(openBookCalled, isFalse);
      expect(resumeCalled, isTrue);
      expect(state.epIndex, 25);
      expect(state.position, const Duration(minutes: 12, seconds: 30));
    });
  });

  group('发现页真实总回数展示', () {
    testWidgets('发现页榜单展示真实回数', (tester) async {
      final state = AppState();
      await tester.runAsync(state.load);

      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            home: Scaffold(
              body: DiscoverView(
                state: state,
                palette: CoverPalette.fallback,
                onOpenBook: (id) async {},
                onOpenLibrary: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 主推位只在封面上下两行字：小标里带真实集数（源站数据，不是本地集表），
      // 演播者退到读屏语义，不再占一行。
      expect(find.textContaining('320 回'), findsWidgets);
      // 热播榜排在首屏外，滚到它再断言，避免 PageView 懒加载导致的假失败。
      await tester.scrollUntilVisible(
        find.text('热播榜'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('单田芳 · 160 回'), findsWidgets);
      // 页头只留标题，不再挂「多少部/多少集」这类说明性小字。
      expect(find.textContaining('部来自源站'), findsNothing);
    });
  });

  group('题材入口', () {
    testWidgets('点题材胶囊进入该分类的搜索结果，只列这个类别的书，关闭即退出', (tester) async {
      final state = AppState();
      await tester.runAsync(state.load);

      String? seedCategory;
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            home: StatefulBuilder(
              builder: (context, setLocal) => Scaffold(
                body: seedCategory == null
                    ? DiscoverView(
                        state: state,
                        palette: CoverPalette.fallback,
                        onOpenBook: (id) async {},
                        onOpenLibrary: () {},
                        onOpenCategory: (c) => setLocal(() => seedCategory = c),
                      )
                    : SearchView(
                        state: state,
                        palette: CoverPalette.fallback,
                        onOpenBook: (id) async {},
                        initialCategory: seedCategory,
                        onClose: () => setLocal(() => seedCategory = null),
                      ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // 页标题固定在滚动区外，用它认「这是发现页」比找滚动区里的标题稳。
      expect(find.text('发现'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('相声'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('相声').first);
      await tester.pump();

      // 落点是搜索页，并且分类已经预选：空关键词直接列出这个类别的全部书目。
      expect(seedCategory, '相声');
      // 搜索页只走源站：题材名进了搜索框，本地书目一条都不该出现。
      final field = tester.widget<CupertinoTextField>(
        find.byType(CupertinoTextField),
      );
      expect(field.controller!.text, '相声');
      expect(find.text('白眉大侠'), findsNothing);
      expect(find.text('郭德纲单口相声全集'), findsNothing);

      await tester.tap(find.byIcon(AppIcons.close).first);
      await tester.pump();
      // 回到发现页要等 feed 重新落地（缓存命中也是一帧之后）。
      await tester.pump(const Duration(milliseconds: 100));
      expect(seedCategory, isNull);
      // 滚动内容已做 Sliver 虚拟化：滑到题材那一带后大标题会被回收，
      // 所以用滚动区**外**常驻的顶栏认「这是发现页」。
      expect(
        find.byKey(const ValueKey<String>('discover-top-bar')),
        findsOneWidget,
      );
    });
  });
}
