/// Task 39（Batch D2）：搜索页 Apple Music 升级。
///
/// 覆盖：最佳结果首卡、即时联想、内联取消键、行内滑动/上下文菜单、HUD 化、
/// 最近搜索单条删除。纪律：不 pumpAndSettle、不 dispose player、
/// showToast 之后结尾 pump(const Duration(seconds: 3))。
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/hot_words.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/ios/search_field.dart';
import 'package:gt_listen/ui/ios/swipe_track_row.dart';
import 'package:gt_listen/models.dart' show CoverPalette;
import 'package:gt_listen/music_platform.dart' show MusicPlatform;
import 'package:gt_listen/ui/music_search_view.dart';
import 'package:gt_listen/ui/search.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

MusicSearchRow songRow(
  String name, {
  String artist = '周杰伦',
  MusicSearchSource source = MusicSearchSource.qq,
}) {
  final song = MusicSong(
    id: name.hashCode,
    name: name,
    artist: artist,
    seconds: 200,
    source: source.platform!,
  );
  return MusicSearchRow(
    kind: MusicSearchKind.song,
    source: source,
    id: name,
    title: name,
    subtitle: artist,
    meta: song.lengthLabel,
    song: song,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    toastMsg.value = '';
  });

  group('纯函数', () {
    test('pickTopSearchResult：少于 2 条返回 null', () {
      final row = songRow('晴天');
      expect(pickTopSearchResult(<MusicSearchRow>[row], '晴天'), isNull);
      expect(pickTopSearchResult(const <MusicSearchRow>[], '晴天'), isNull);
      expect(
        pickTopSearchResult(<MusicSearchRow>[row, songRow('夜曲')], '  '),
        isNull,
      );
    });

    test('pickTopSearchResult：歌手查询压住歌手名拼盘翻唱，选官方无损带封面', () {
      final official = MusicSearchRow(
        kind: MusicSearchKind.song,
        source: MusicSearchSource.qq,
        id: 'official',
        title: '光年之外',
        subtitle: 'G.E.M.邓紫棋',
        cover: 'https://example.com/gem-cover.jpg',
        quality: '无损',
        song: MusicSong(
          id: 1,
          name: '光年之外',
          artist: 'G.E.M.邓紫棋',
          seconds: 200,
          source: MusicPlatform.qq,
        ),
      );
      final spam = songRow(
        'G.E.M.邓紫棋 (夜空中最亮的星)',
        artist: 'G.E.M.邓紫棋',
      );
      final rows = <MusicSearchRow>[
        MusicSearchRow(
          kind: MusicSearchKind.song,
          source: MusicSearchSource.netease,
          id: 'spam',
          title: spam.title,
          subtitle: spam.subtitle,
          meta: spam.meta,
          quality: '128K',
          song: spam.song,
        ),
        official,
      ];
      final picked = pickTopSearchResult(rows, 'G.E.M.邓紫棋');
      expect(picked?.title, '光年之外', reason: '歌手名拼盘翻唱不能压住官方无损');
      expect(picked?.quality, '无损');
      expect(picked?.cover, isNotEmpty);
    });

    test('pickTopSearchResult：多条时优先精确 / 前缀匹配，否则回第一条', () {
      final rows = <MusicSearchRow>[
        songRow('夜曲'),
        songRow('晴天'),
        songRow('晴天', source: MusicSearchSource.netease),
      ];
      expect(pickTopSearchResult(rows, '晴天')?.title, '晴天');
      expect(
        pickTopSearchResult(rows, '晴天')?.source,
        MusicSearchSource.qq,
        reason: '精确匹配的第一条',
      );
      final prefixed = <MusicSearchRow>[
        songRow('稻香'),
        songRow('稻香（Live）'),
      ];
      expect(pickTopSearchResult(prefixed, '稻香')?.title, '稻香');
      expect(pickTopSearchResult(rows, '找不着')?.title, '夜曲');
      // 非歌曲不参与最佳结果。
      final nonSongs = <MusicSearchRow>[
        const MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.netease,
          id: '1',
          title: '周杰伦',
        ),
        const MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.qq,
          id: '2',
          title: '林俊杰',
        ),
      ];
      expect(pickTopSearchResult(nonSongs, '周杰伦'), isNull);
    });

    test('buildSearchSuggestions：历史优先、大小写无关去重、排除原词、limit 截断', () {
      final result = buildSearchSuggestions(
        'Jay',
        history: <String>['Jay Chou', 'jay chou', '周杰伦', 'jay'],
        hotWords: <String>['JAY', 'Jay-Z', '林俊杰'],
      );
      expect(result, <String>['Jay Chou', 'Jay-Z']);
      expect(
        buildSearchSuggestions(
          '晴天',
          history: const <String>['晴天'],
          hotWords: const <String>['晴天'],
        ),
        isEmpty,
      );
      expect(
        buildSearchSuggestions(
          '周',
          history: const <String>['周杰伦', '周笔畅'],
          hotWords: const <String>['周深', '周华健'],
          limit: 2,
        ),
        <String>['周杰伦', '周笔畅'],
      );
    });
  });

  testWidgets('IosSearchField(glass: true)：放大镜是裸 Icon、无彩色底框，聚焦玻璃壳保持无色', (tester) async {
    final controller = TextEditingController(text: '晴天');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: IosSearchField(controller: controller, glass: true),
          ),
        ),
      ),
    );
    await tester.pump();

    // 放大镜是单枚裸 Icon：无 AnimatedContainer / ColoredBox / DecoratedBox
    // 包裹它（glass 分支整个子树里不该有任何带底色的容器）。
    final searchIcons = find.byIcon(AppIcons.searchCupertino);
    expect(searchIcons, findsOneWidget);
    // glass 分支不走 AnimatedContainer（那是非 glass 的纯色壳分支）。
    expect(find.byType(AnimatedContainer), findsNothing,
        reason: 'glass: true 不能渲染带底色的 AnimatedContainer');

    // 聚焦后玻璃壳保持无色：仍无 AnimatedContainer，放大镜仍是裸 Icon。
    await tester.tap(find.byType(CupertinoTextField));
    await tester.pump();
    expect(find.byType(AnimatedContainer), findsNothing,
        reason: '聚焦后玻璃壳不得染上彩色 AnimatedContainer');
    expect(find.byIcon(AppIcons.searchCupertino), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('IosSearchField：showCancel 时渲染取消键并响应点击', (tester) async {
    var taps = 0;
    final controller = TextEditingController(text: '晴天');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: IosSearchField(
            controller: controller,
            showCancel: true,
            onCancel: () => taps++,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('search-cancel-btn')), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-cancel-btn')));
    await tester.pump();
    expect(taps, 1);

    // 不传参时其它调用方零变化：没有取消键。
    final plain = TextEditingController();
    addTearDown(plain.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: IosSearchField(controller: plain)),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('search-cancel-btn')), findsNothing);
  });

  Future<void> pumpView(
    WidgetTester tester, {
    required Future<List<MusicSearchRow>> Function(
      MusicSearchKind,
      String,
      List<MusicSearchSource>,
    )
    rowSearcher,
    Map<String, Object> prefs = const <String, Object>{},
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues(prefs);
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: MusicSearchView(
            state: AppState(),
            onOpenBook: (id) async {},
            onOpenPlaylist: (_) {},
            onClose: () {},
            rowSearcher: rowSearcher,
            hotWords: HotWords(loader: () async => const <String, List<String>>{}),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// iOS 26 Browse 态：初始打开不弹键盘，范围切换条 / 历史 / 热门都不在树上。
  /// 要断言这些控件，必须先聚焦玻璃搜索胶囊进入 Focused 态。
  Future<void> focus(WidgetTester tester) async {
    await tester.tap(find.byType(CupertinoTextField));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(EditableText), text);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  testWidgets('Browse 态无键盘无筛选；聚焦后玻璃范围切换条滑块从 centerLeft 滑向 centerRight', (tester) async {
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );
    // 前置守卫：iOS 26 Browse 落地态只有大标题 + 浏览分类 + 底部搜索 Dock，
    // 没有范围切换条 / 类型药丸 / 历史 / 热词，也没有 IosSegmented。
    expect(find.byKey(const ValueKey('search-large-title')), findsOneWidget);
    expect(find.text('浏览分类'), findsOneWidget);
    expect(find.byKey(const ValueKey('music-search-scope')), findsNothing);
    expect(find.text('历史搜索'), findsNothing);

    await focus(tester);
    // Focused 态才亮出单玻璃范围切换条（不再有 IosSegmented）。
    expect(find.byType(IosSegmented), findsNothing);
    expect(find.text('历史搜索'), findsNothing); // 无历史时热词面不含历史标题

    final scope = find.byKey(const ValueKey('music-search-scope'));
    expect(scope, findsOneWidget);
    expect(
      tester.widget<AnimatedAlign>(find.descendant(
        of: scope,
        matching: find.byType(AnimatedAlign),
      )).alignment,
      Alignment.centerLeft,
    );
    expect(find.text('全网'), findsOneWidget);
    expect(find.text('音乐库'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('search-scope-library')));
    await tester.pump();
    expect(
      tester.widget<AnimatedAlign>(find.descendant(
        of: scope,
        matching: find.byType(AnimatedAlign),
      )).alignment,
      Alignment.centerRight,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('最近搜索：IosGroupedCard + 时钟图标，点词/单删/清空都可用', (tester) async {
    await pumpView(
      tester,
      prefs: <String, Object>{
        'search.history.v1': <String>['稻香', '晴天', '夜曲'],
      },
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );
    await focus(tester);

    expect(find.text('历史搜索'), findsOneWidget);
    expect(find.text('清空'), findsOneWidget);
    final delete = find.byKey(const ValueKey('search-history-del-晴天'));
    expect(delete, findsOneWidget);
    final card = find.ancestor(
      of: delete,
      matching: find.byType(IosGroupedCard),
    );
    expect(card, findsOneWidget);
    expect(
      find.descendant(
        of: card,
        matching: find.byIcon(CupertinoIcons.clock),
      ),
      findsNWidgets(3),
    );
    // AppIcons.close 是自定义画的路径，按 key 找到删除键即证明行内删除入口在。
    expect(
      tester.widget<GestureDetector>(delete).onTap,
      isNotNull,
      reason: '前置守卫：删除键确有点击回调，后续断言点击生效',
    );
    await tester.tap(delete);
    await tester.pump();
    await tester.pump();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('search.history.v1'), <String>['稻香', '夜曲']);

    // 清空整段历史。
    await tester.tap(find.text('清空'));
    await tester.pump();
    await tester.pump();
    expect(find.text('历史搜索'), findsNothing);
    expect(
      (await SharedPreferences.getInstance()).getStringList('search.history.v1'),
      isEmpty,
    );

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('最近搜索：点历史词填回搜索框并触发搜索', (tester) async {
    await pumpView(
      tester,
      prefs: <String, Object>{
        'search.history.v1': <String>['稻香'],
      },
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );
    await focus(tester);
    // 前置守卫：历史词在聚焦空态可见。
    expect(find.text('稻香'), findsOneWidget);
    await tester.tap(find.text('稻香'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.widget<CupertinoTextField>(find.byType(CupertinoTextField))
          .controller!
          .text,
      '稻香',
    );
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Top Result hero：最佳结果 + 播放键在 390x844 无 overflow', (tester) async {
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => <MusicSearchRow>[
        songRow('晴天'),
        songRow('夜曲'),
      ],
    );
    await type(tester, '晴天');
    // 前置守卫：只有 ≥2 首命中时才出现 hero（pickTopSearchResult 契约）。
    final hero = find.byKey(const ValueKey('search-top-result'));
    expect(hero, findsOneWidget);
    expect(
      find.descendant(of: hero, matching: find.text('最佳结果')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: hero,
        matching: find.byKey(const ValueKey('search-top-result-play')),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('IosSearchField：不传 focusNode 时内部 fallback 聚焦并可销毁', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: IosSearchField(controller: controller, autofocus: true),
        ),
      ),
    );
    await tester.pump();
    final field = tester.widget<CupertinoTextField>(
      find.byType(CupertinoTextField),
    );
    final fallback = field.focusNode;
    expect(fallback, isNotNull);
    expect(fallback!.hasFocus, isTrue);
    // 卸载后内部节点必须被关掉，不能泄漏到下一个测试。
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    await tester.pump();
    expect(fallback.hasFocus, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SearchView：输入后显示取消，点击清空文本', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: SearchView(
            state: AppState(),
            palette: CoverPalette.fallback,
            onOpenBook: (id) async {},
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    // iOS 26：全新搜索 Browse 落地态不弹键盘；输入后有词即进入激活态，
    // 底部右侧玻璃球从「关闭」换成 Semantics('取消搜索') 的 ✕ orb（无「取消」文字）。
    await tester.enterText(find.byType(CupertinoTextField), '晴天');
    await tester.pump();
    expect(find.byKey(const ValueKey('search-cancel-btn')), findsOneWidget);
    expect(find.text('取消'), findsNothing);
    expect(
      find.bySemanticsLabel('取消搜索'),
      findsWidgets,
      reason: '取消是圆形玻璃球，靠语义标签暴露给无障碍/测试',
    );
    // 取消键从屏外滑入，等一帧动画走完再点，否则中心点在 390dp 之外。
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('search-cancel-btn')));
    await tester.pump();
    expect(
      tester.widget<CupertinoTextField>(find.byType(CupertinoTextField))
          .controller!
          .text,
      isEmpty,
    );
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('最近搜索：单条删除只抹一条并落盘，清空仍在', (tester) async {
    await pumpView(
      tester,
      prefs: <String, Object>{
        'search.history.v1': <String>['稻香', '晴天', '夜曲'],
      },
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );
    await focus(tester);

    expect(find.text('清空'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-history-del-晴天')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-history-del-晴天')));
    await tester.pump();
    await tester.pump();

    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getStringList('search.history.v1'),
      <String>['稻香', '夜曲'],
    );
    expect(find.text('晴天'), findsNothing);
    expect(find.text('稻香'), findsOneWidget);
    expect(find.text('夜曲'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('≥2 首歌：渲染最佳结果卡且不重复渲染被挑中的歌名', (tester) async {
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => <MusicSearchRow>[
        songRow('晴天'),
        songRow('夜曲'),
      ],
    );
    await type(tester, '晴天');

    expect(find.byKey(const ValueKey('search-top-result')), findsOneWidget);
    // iOS 26：最佳结果是独立 Elevated Hero 卡，被挑中的那首已从下面编号列表移除，
    // 不再重复（列表里只有「夜曲」）。
    expect(
      find.descendant(
        of: find.byType(IosGroupedSliver),
        matching: find.text('晴天'),
      ),
      findsNothing,
    );
    expect(find.text('夜曲'), findsOneWidget);
    expect(find.text('歌曲（2）'), findsOneWidget);
    // 行内滑动动作与行尾 ⋯ 都在。
    expect(find.byType(AppleSwipeTrackRow), findsWidgets);
    expect(find.byKey(const ValueKey('search-song-menu-夜曲')), findsOneWidget);
  });

  testWidgets('无试听地址时报错走 showToast，不再是 SnackBar', (tester) async {
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => <MusicSearchRow>[
        const MusicSearchRow(
          kind: MusicSearchKind.song,
          source: MusicSearchSource.migu,
          id: 'no-url',
          title: '只检索',
          subtitle: '周杰伦',
          meta: '3:20',
        ),
        songRow('晴天'),
      ],
    );
    await type(tester, '晴天');

    // 一条无 song 的行不会触发最佳结果卡（挑中的是晴天，列表里仍留着那行）。
    await tester.tap(find.text('只检索'));
    await tester.pump();

    expect(toastMsg.value, contains('没有试听地址'));
    expect(find.byType(SnackBar), findsNothing);

    await tester.pump(const Duration(seconds: 3));
  });
}
