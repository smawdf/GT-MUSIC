import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/meilo_type.dart';
import 'package:gt_listen/hot_words.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/ios/category_grid.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/ios/nav.dart';
import 'package:gt_listen/ui/ios/search_field.dart';
import 'package:gt_listen/ui/music_search_view.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 音乐模式搜索页：三个维度（关键词 / 类型 / 平台）与两条链路。
///
/// 与听书那页（test/search_page_test.dart）分开测：这一页一条结果是**一首歌**，
/// 点开要整批入队再播；类型与平台维度只有音乐才有。这里锁四件事：
/// 骨架跟听书页同构、五个类型 × 五家平台都摆得出来、缺格给的是空态而不是隐藏、
/// 点一行能把整批结果排进队列。
void main() {
  MusicSearchRow songRow(
    String name, {
    MusicSearchSource source = MusicSearchSource.qq,
    String artist = '周杰伦',
    String quality = '',
    int seconds = 299,
  }) {
    final platform = source.platform!;
    return MusicSearchRow(
      kind: MusicSearchKind.song,
      source: source,
      id: name,
      title: name,
      subtitle: artist,
      meta: MusicSong(
        id: name.hashCode,
        name: name,
        artist: artist,
        seconds: seconds,
        source: platform,
      ).lengthLabel,
      quality: quality,
      song: MusicSong(
        id: name.hashCode,
        name: name,
        artist: artist,
        seconds: seconds,
        source: platform,
      ),
    );
  }

  /// 咪咕的一行：现在也能播（mg rid 走 lx-mg 音源）。
  MusicSearchRow miguSong(String name, {String artist = '周杰伦'}) {
    final song = MusicSong(
      id: name.hashCode,
      name: name,
      artist: artist,
      seconds: 200,
      source: MusicPlatform.migu,
      rid: 'mg:$name',
    );
    return MusicSearchRow(
      kind: MusicSearchKind.song,
      source: MusicSearchSource.migu,
      id: name,
      title: name,
      subtitle: artist,
      meta: song.lengthLabel,
      song: song,
    );
  }

  Future<void> pumpView(
    WidgetTester tester, {
    Future<List<MusicSearchRow>> Function(
      MusicSearchKind,
      String,
      List<MusicSearchSource>,
    )?
    rowSearcher,
    MusicSearchKind? initialKind,
    String? initialQuery,
    Future<List<RemoteBook>> Function(String keyword, String order)?
    biliSearcher,
    Future<void> Function(RemoteBook book)? onOpenRemote,
    Widget Function(BuildContext, String, void Function(String))? bookSurface,
    bool initialBookSurface = false,
    HotWords? hotWords,
    Future<List<MusicSearchRow>> Function(
      MusicSearchKind,
      String,
      List<MusicSearchSource>,
      int,
      int,
    )?
    pagedSearcher,
    Map<String, Object> prefs = const <String, Object>{},
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues(prefs);
    await tester.pumpWidget(
      _host(
        tester,
        state: AppState(),
        rowSearcher: rowSearcher,
        initialKind: initialKind,
        initialQuery: initialQuery,
        biliSearcher: biliSearcher,
        onOpenRemote: onOpenRemote,
        bookSurface: bookSurface,
        initialBookSurface: initialBookSurface,
        hotWords: hotWords,
        pagedSearcher: pagedSearcher,
      ),
    );
    await tester.pump();
  }

  /// iOS 26 三态：未聚焦的空词页是浏览态，先点浮动搜索栏里的输入框进入聚焦态，
  /// 再打字；聚焦后类型药丸 / 来源药丸 / 历史 / 热门才出现。
  Future<void> focus(WidgetTester tester) async {
    await tester.tap(find.byType(CupertinoTextField));
    await tester.pumpAndSettle();
  }

  /// 打字 + 跨过 320ms 去抖，再让异步结果落屏。
  Future<void> type(WidgetTester tester, String text) async {
    await focus(tester);
    await tester.enterText(find.byType(EditableText), text);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  /// 类型药丸条是横向 ListView，末几颗可能要滑进视口才点得到。
  Future<void> tapKind(WidgetTester tester, String keyValue) async {
    // 横向药丸条：先把最右侧滑进视口，让末几颗出现在树里。
    final strips = find.byWidgetPredicate(
      (Widget w) =>
          w is ListView && w.scrollDirection == Axis.horizontal,
    );
    for (var i = 0; i < strips.evaluate().length; i++) {
      await tester.drag(strips.at(i), const Offset(-400, 0));
      await tester.pump();
    }
    final finder = find.byKey(ValueKey(keyValue), skipOffstage: false);
    await tester.tap(finder);
    await tester.pump();
  }

  /// 点右对齐的来源药丸 → 模态面板 → 选一家 → 等结果落屏。
  Future<void> pickSource(WidgetTester tester, String label) async {
    await tester.tap(find.byKey(const ValueKey('search-source-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('search-source-option-$label')));
    await tester.pumpAndSettle();
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  testWidgets('空词落地态：顶栏 pin + 大标题 + 范围筛选 + 热门搜索（无浏览分类）', (tester) async {
    await pumpView(tester);

    expect(find.byType(SliverPersistentHeader), findsOneWidget);
    expect(find.byType(IosLargeTitle), findsOneWidget);
    expect(find.byType(IosTopBar), findsOneWidget);
    expect(find.byType(IosSearchField), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsOneWidget);
    final title = tester.widget<Text>(find.text('搜索'));
    expect(title.style?.fontSize, MeiloType.largeTitle(0).fontSize);
    expect(IosKit.rowHeight, 52);
    // 分类浏览已由发现页承接，搜索页首屏直达范围筛选与热门搜索。
    expect(find.text('浏览分类'), findsNothing);
    expect(find.byType(SliverCategoryGrid), findsNothing);
    expect(find.byKey(const ValueKey('music-search-scope')), findsOneWidget);
    expect(find.text('热门搜索'), findsOneWidget);
  });

  testWidgets('首屏即展示全网/音乐库范围 + 五个类型药丸，输入后展示来源药丸（含 B站）', (
    tester,
  ) async {
    await pumpView(
      tester,
      biliSearcher: (kw, order) async => const <RemoteBook>[],
      bookSurface: (ctx, kw, pickKeyword) => const SizedBox.shrink(),
    );

    expect(find.byKey(const ValueKey('music-search-scope')), findsOneWidget);
    // 没有 IosSegmented：类型已换成单行轻量药丸。
    expect(find.byType(IosSegmented), findsNothing);

    // 四个音乐类型药丸 + 听书第五格，各自有稳定 ValueKey。
    for (final kind in MusicSearchKind.values) {
      expect(
        find.byKey(ValueKey('search-kind-${kind.name}')),
        findsOneWidget,
        reason: kind.label,
      );
    }
    expect(find.byKey(const ValueKey('search-kind-book')), findsOneWidget);

    // 来源药丸只在有词时出现：打一个词让它露脸，再点开模态面板。
    await tester.enterText(find.byType(EditableText), '测试');
    await tester.pump();
    expect(find.byKey(const ValueKey('search-source-picker')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-source-picker')));
    await tester.pumpAndSettle();
    for (final label in <String>[
      '全部',
      '网易云',
      'QQ音乐',
      '酷我音乐',
      '酷狗音乐',
      '咪咕音乐',
      'B站',
    ]) {
      expect(
        find.byKey(ValueKey('search-source-option-$label')),
        findsOneWidget,
        reason: label,
      );
    }
  });

  testWidgets('点「听书」：同一页换结果面，不压新页也不发音乐请求', (tester) async {
    final askedKeywords = <String>[];
    await pumpView(
      tester,
      bookSurface: (ctx, kw, pickKeyword) => Column(
        children: <Widget>[
          Text('听书面:$kw'),
          GestureDetector(
            onTap: () => pickKeyword('隋唐演义'),
            child: const Text('种子:隋唐演义'),
          ),
        ],
      ),
      rowSearcher: (kind, kw, sources) async {
        askedKeywords.add(kw);
        return const <MusicSearchRow>[];
      },
    );

    await type(tester, '三国');
    final before = askedKeywords.length;
    expect(find.text('听书面:三国'), findsNothing);

    await tapKind(tester, 'search-kind-book');

    // 换面不换页：顶栏、大标题、搜索框、类型药丸都在，只有结果区换了 —— 亮在
    // 第五格「听书」，来源药丸收起（听书面下没有哪家在生效）。
    expect(find.byType(IosLargeTitle), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsOneWidget);
    expect(find.byKey(const ValueKey('search-kind-book')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-source-picker')), findsNothing);
    expect(find.text('听书面:三国'), findsOneWidget);
    // 关键词跟着过来了，但音乐那几家一次都没再问。
    expect(askedKeywords.length, before);

    // 听书面里点种子词 = 写回同一个搜索框，不新开一个框。
    await tester.tap(find.text('种子:隋唐演义'));
    await tester.pump();
    expect(find.text('听书面:隋唐演义'), findsOneWidget);
    expect(askedKeywords.length, before);

    // 点类型药丸里任一音乐类型 = 退回音乐面，并按当前词重问一次。
    await tapKind(tester, 'search-kind-song');
    await settle(tester);
    expect(find.byKey(const ValueKey('search-kind-song')), findsOneWidget);
    expect(find.text('听书面:隋唐演义'), findsNothing);
    expect(askedKeywords.last, '隋唐演义');
    expect(askedKeywords.length, before + 1);
  });

  testWidgets('带题材进来：落地就在听书面，分段亮在听书那格、平台药丸不摆', (tester) async {
    await pumpView(
      tester,
      initialQuery: '相声',
      initialBookSurface: true,
      bookSurface: (ctx, kw, pickKeyword) => Text('听书面:$kw'),
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );

    expect(find.text('听书面:相声'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-kind-book')), findsOneWidget);
    // 听书面下没有来源在生效：来源药丸不摆。
    expect(find.byKey(const ValueKey('search-source-picker')), findsNothing);
    expect(find.text('全部'), findsNothing);
  });

  testWidgets('不给回调时类型药丸条不摆「听书」那格（单页 pump 不该多一颗死按钮）', (
    tester,
  ) async {
    await pumpView(tester);
    await focus(tester);
    expect(find.byKey(const ValueKey('search-kind-book')), findsNothing);
  });

  testWidgets('聚焦空词摆热搜词，不摆历史（Title-3 标题 + 右对齐来源药丸）', (
    tester,
  ) async {
    await pumpView(tester);
    await focus(tester);

    // 热门搜索是 Title-3 粗体小标题，不是 IosSectionHeader。
    expect(find.byType(IosSectionHeader), findsNothing);
    expect(find.text('热门搜索'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-source-picker')), findsOneWidget);
    expect(find.text('周杰伦'), findsOneWidget);
    expect(find.text('林俊杰'), findsOneWidget);
    expect(find.text('历史搜索'), findsNothing);
  });

  testWidgets('搜「发如雪」：两源各留一条，歌手在副标题、平台在行尾、音质在右侧', (tester) async {
    final asked = <List<MusicSearchSource>>[];
    final kinds = <MusicSearchKind>[];
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async {
        kinds.add(kind);
        asked.add(sources);
        return <MusicSearchRow>[
          songRow('发如雪', quality: '无损'),
          songRow('发如雪', source: MusicSearchSource.kugou, quality: '320K'),
        ];
      },
    );

    await type(tester, '发如雪');

    // 默认「全部」= 四家一次问完（咪咕没有试听直链，歌曲类不掺它），类型是歌曲。
    expect(kinds, <MusicSearchKind>[MusicSearchKind.song]);
    expect(asked.single, MusicSearchSource.values);

    // ≥2 首歌时「最佳结果」独占一张 Hero 卡，摆在 IosGroupedSliver 上方；
    // 分组里只剩 N-1 行，但全场 IosListRow 总数仍是 N（卡片本身也是一行）。
    expect(find.byKey(const ValueKey('search-top-result')), findsOneWidget);
    expect(find.byType(IosGroupedSliver), findsOneWidget);
    // 不去重：同一首歌两家各一行。副标题整条留给「歌手 · 专辑」（专辑是
    // 同平台重名时唯一能分辨的字段），来源换成行尾一枚裸字小牌。
    // 只在结果行里数歌名（搜索框里也有一份「发如雪」）。
    expect(
      find.descendant(of: find.byType(IosListRow), matching: find.text('发如雪')),
      findsNWidgets(2),
    );
    expect(find.byType(IosListRow), findsNWidgets(2));
    expect(find.text('周杰伦'), findsNWidgets(2));
    expect(find.text('QQ'), findsOneWidget);
    expect(find.text('酷狗'), findsOneWidget);
    expect(find.text('无损'), findsOneWidget);
    expect(find.text('320K'), findsOneWidget);
    expect(find.text('4:59'), findsNWidgets(2));
    expect(find.text('歌曲（2）'), findsOneWidget);
  });

  testWidgets('点平台药丸：只问那一家，旧结果当场清掉', (tester) async {
    final asked = <List<MusicSearchSource>>[];
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async {
        asked.add(sources);
        return <MusicSearchRow>[songRow('夜曲')];
      },
    );

    await type(tester, '夜曲');
    expect(asked.single, MusicSearchSource.values);

    await pickSource(tester, '酷我音乐');

    expect(asked.last, <MusicSearchSource>[MusicSearchSource.kuwo]);
    expect(find.text('歌曲（1）'), findsOneWidget);
  });

  testWidgets('切换到歌单失败时，旧歌曲不会冒充歌单，重试仍查歌单', (tester) async {
    final asked = <MusicSearchKind>[];
    await pumpView(tester, rowSearcher: (kind, kw, sources) async {
      asked.add(kind);
      if (kind == MusicSearchKind.song) return [songRow('旧歌曲')];
      throw Exception('offline');
    });
    await type(tester, '周杰伦');
    expect(find.text('旧歌曲'), findsOneWidget);
    await tapKind(tester, 'search-kind-playlist');
    await settle(tester);
    expect(find.text('旧歌曲'), findsNothing);
    expect(find.text('歌单（1）'), findsNothing);
    await tester.tap(find.text('重试'));
    await settle(tester);
    expect(asked, [MusicSearchKind.song, MusicSearchKind.playlist, MusicSearchKind.playlist]);
  });

  testWidgets('全部搜索中两处失败可独立重试，B站长列表按需构建', (tester) async {
    var musicCalls = 0;
    var biliCalls = 0;
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async {
        if (++musicCalls == 1) throw Exception('offline');
        return [songRow('夜曲')];
      },
      biliSearcher: (kw, order) async {
        if (++biliCalls == 1) throw Exception('offline');
        return [
          for (var i = 0; i < 65; i++)
            RemoteBook(
              id: 'BV$i', title: '现场视频$i', artist: '歌手', author: '', cover: '',
              desc: '', categoryId: '', sourceId: RemoteBook.bili, episodeCount: 0,
            ),
        ];
      },
    );
    await type(tester, '夜曲');
    await settle(tester);
    await tester.tap(find.text('B站搜索暂时无响应，请轻点重试'));
    await settle(tester);
    expect([musicCalls, biliCalls], [1, 2]);
    expect(find.text('现场视频0'), findsOneWidget);
    expect(find.text('现场视频29', skipOffstage: false), findsNothing);
    await tester.tap(find.text('重试'));
    await settle(tester);
    expect([musicCalls, biliCalls], [2, 2]);
    expect(find.text('歌曲（1）'), findsOneWidget);
    expect(find.text('B站（65）'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -4000));
    await settle(tester);
    await tester.tap(find.text('显示更多（还有 35 条）'));
    await settle(tester);
    expect(find.text('现场视频30'), findsOneWidget);
  });

  testWidgets('换类型换的是接口，不是给同一张表加过滤', (tester) async {
    final kinds = <MusicSearchKind>[];
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async {
        kinds.add(kind);
        return <MusicSearchRow>[
          MusicSearchRow(
            kind: kind,
            source: MusicSearchSource.netease,
            id: '7',
            title: '夜跑歌单',
            subtitle: '小张',
            meta: '90 首',
          ),
        ];
      },
    );

    await type(tester, '夜跑');
    expect(kinds, <MusicSearchKind>[MusicSearchKind.song]);

    await tapKind(tester, 'search-kind-playlist');
    await settle(tester);

    expect(kinds.last, MusicSearchKind.playlist);
    expect(find.text('夜跑歌单'), findsOneWidget);
    expect(find.text('歌单（1）'), findsOneWidget);
  });

  testWidgets('咪咕的歌能播：不再标「仅检索」', (tester) async {
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => <MusicSearchRow>[
        miguSong('花海'),
      ],
    );

    await type(tester, '花海');
    expect(find.text('花海'), findsWidgets);
    // 可播行不画「仅检索」牌。
    expect(find.text('仅检索'), findsNothing);
  });

  testWidgets('一条都没搜到：空态写着关键词', (tester) async {
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );

    await type(tester, '不存在的歌');

    expect(find.text('没有找到「不存在的歌」'), findsOneWidget);
    expect(find.text('换个歌名、艺术家，或少打一个字'), findsOneWidget);
    expect(tester.widget<IosEmpty>(find.byType(IosEmpty)).icon, AppIcons.search);
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('请求异常与空结果分开，重试使用相同的关键词', (tester) async {
    final queries = <String>[];
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async {
        queries.add(kw);
        if (queries.length == 1) throw Exception('offline');
        return [songRow(kw)];
      },
    );
    await type(tester, '晴天');
    expect(tester.widget<IosEmpty>(find.byType(IosEmpty)).icon, AppIcons.cloudOff);
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await settle(tester);
    expect(queries, ['晴天', '晴天']);
    expect(find.text('歌曲（1）'), findsOneWidget);
  });

  testWidgets('点一行：从这首起整批入队并交给 Shell 开播', (tester) async {
    final opened = <String>[];
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    await tester.pumpWidget(
      _host(
        tester,
        state: state,
        opened: opened,
        rowSearcher: (kind, kw, sources) async => <MusicSearchRow>[
          songRow('发如雪'),
          songRow('夜曲', source: MusicSearchSource.kugou),
        ],
      ),
    );
    await tester.pump();

    await type(tester, '周杰伦');
    // ≥2 首歌时最佳结果独占 Hero 卡：发如雪在那张卡上，不在 IosGroupedSliver 里。
    final hero = find.byKey(const ValueKey('search-top-result'));
    expect(hero, findsOneWidget);
    expect(
      find.descendant(of: hero, matching: find.text('发如雪')),
      findsOneWidget,
    );

    await tester.tap(hero);
    await tester.pump();
    await tester.pump();

    expect(opened, hasLength(1));
    expect(opened.single, isNotEmpty);
    // 整批进队：放完第一首还有下一首，而不是停在单曲上。
    expect(state.queue.length, 2);
  });

  testWidgets('预选类型：从播放页点艺术家进来就落在「艺术家」，不再按歌曲搜一遍', (tester) async {
    final asked = <MusicSearchKind>[];
    await pumpView(
      tester,
      initialKind: MusicSearchKind.artist,
      initialQuery: '周杰伦',
      rowSearcher: (kind, kw, sources) async {
        asked.add(kind);
        return <MusicSearchRow>[
          const MusicSearchRow(
            kind: MusicSearchKind.artist,
            source: MusicSearchSource.netease,
            id: '6452',
            title: '周杰伦',
            subtitle: '网易云音乐',
            meta: '30 张专辑',
          ),
        ];
      },
    );
    await settle(tester);

    expect(asked, isNotEmpty);
    expect(asked.every((k) => k == MusicSearchKind.artist), isTrue);
    expect(find.textContaining('艺术家（'), findsOneWidget);
  });

  testWidgets('B 站单开一段：五家都空时也能给出可播的答案', (tester) async {
    final opened = <RemoteBook>[];
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      _host(
        tester,
        state: AppState(),
        rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
        biliSearcher: (kw, order) async => <RemoteBook>[
          RemoteBook(
            id: 'BV1yy411c7mE',
            title: 'Adele - Hello (Official Music Video)',
            artist: 'AdeleVEVO',
            author: '',
            cover: '',
            desc: '',
            categoryId: '',
            sourceId: RemoteBook.bili,
            episodeCount: 0,
            heat: 98765432,
          ),
        ],
        onOpenRemote: (book) async => opened.add(book),
      ),
    );
    await tester.pump();

    await type(tester, 'Adele');
    await settle(tester);

    // 五家 0 条，但 B 站有 —— 不能只剩一整屏空态。
    expect(find.text('B站（1）'), findsOneWidget);
    expect(find.text('Adele - Hello (Official Music Video)'), findsOneWidget);
    expect(find.text('没有找到「Adele」'), findsOneWidget);

    await tester.tap(find.text('Adele - Hello (Official Music Video)'));
    await tester.pump();
    await tester.pump();

    expect(opened, hasLength(1));
    expect(opened.single.id, 'BV1yy411c7mE');
  });

  testWidgets('点 B站药丸：只问 B站，五家一条请求都不发', (tester) async {
    final asked = <List<MusicSearchSource>>[];
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async {
        asked.add(sources);
        return const <MusicSearchRow>[];
      },
      biliSearcher: (kw, order) async => <RemoteBook>[
        RemoteBook(
          id: 'BV1yy411c7mE',
          title: 'Adele - Hello (Official Music Video)',
          artist: 'AdeleVEVO',
          author: '',
          cover: '',
          desc: '',
          categoryId: '',
          sourceId: RemoteBook.bili,
          episodeCount: 0,
          heat: 98765432,
        ),
      ],
      onOpenRemote: (book) async {},
    );

    await type(tester, 'Adele');
    await settle(tester);
    // 默认「全部」：四家（不含咪咕）问过一次，B 站另起一段并排在下面。
    expect(asked.single, MusicSearchSource.values);
    expect(find.text('B站（1）'), findsOneWidget);
    expect(find.text('没有找到「Adele」'), findsOneWidget);

    await pickSource(tester, 'B站');

    // 换成 B站 那一格：只剩它那一段，五家一次都不再问、也不再有「没有找到」。
    expect(asked, hasLength(1));
    expect(find.text('B站（1）'), findsOneWidget);
    expect(find.text('Adele - Hello (Official Music Video)'), findsOneWidget);
    expect(find.text('没有找到「Adele」'), findsNothing);
    expect(find.text('歌曲（0）'), findsNothing);
    // B 站不吃类型分段，页面必须把这点写在脸上，否则分段就成了哑按钮。
    expect(find.textContaining('轻点条目即可解析章节并播放'), findsOneWidget);
  });

  testWidgets('B 站排序切换：点「最新」按 pubdate 重问一次', (tester) async {
    final orders = <String>[];
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
      biliSearcher: (kw, order) async {
        orders.add(order);
        return <RemoteBook>[
          RemoteBook(
            id: 'BV1yy411c7mE',
            title: '郭德纲于谦 相声《我的黑帮爷爷》',
            artist: '今晚睡这',
            author: '',
            cover: '',
            desc: '',
            categoryId: '',
            sourceId: RemoteBook.bili,
            episodeCount: 0,
            heat: 308029,
            publishedAt: 1762900000,
          ),
        ];
      },
    );

    await type(tester, '郭德纲');
    await settle(tester);

    // 默认综合（totalrank）。
    expect(orders, contains('totalrank'));
    // 第二条 B 站行副标题应带出发布时间，证明 publishedAt 被解析并渲染。
    expect(find.textContaining('2025-11-'), findsWidgets);

    // B 站小节标题右侧的两档分段：点「最新」应按 pubdate 重问一次。
    expect(find.text('最新'), findsOneWidget);
    await tester.tap(find.text('最新'));
    await settle(tester);

    expect(orders.last, 'pubdate');
    expect(orders.where((o) => o == 'pubdate'), hasLength(1));
  });

  testWidgets('没注入 B 站那一路：整段不出现', (tester) async {
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => <MusicSearchRow>[
        songRow('发如雪'),
      ],
    );

    await type(tester, '周杰伦');
    expect(find.text('发如雪'), findsWidgets);
    expect(find.textContaining('B站'), findsNothing);
  });

  testWidgets('空态热词是真榜单：全部摆交错榜，选中哪家就摆哪家的榜', (tester) async {
    await pumpView(
      tester,
      hotWords: HotWords(
        loader: () async => <String, List<String>>{
          'wy': <String>['网易榜一', '网易榜二'],
          'qq': <String>['QQ榜一'],
        },
      ),
    );
    await settle(tester);
    await focus(tester);

    // 「全部」把几家轮转交错：每家都要露脸，不能前八个全来自一家。
    expect(find.text('热门搜索'), findsOneWidget);
    expect(find.text('网易榜一'), findsOneWidget);
    expect(find.text('QQ榜一'), findsOneWidget);

    // 选中网易云 → 只摆网易云那份，标题写明是哪家的榜。
    await pickSource(tester, '网易云');
    expect(find.text('网易云热搜'), findsOneWidget);
    expect(find.text('QQ榜一'), findsNothing);
    expect(find.text('网易榜二'), findsOneWidget);
  });

  testWidgets('空闲热搜页切换来源面板停留在对应热榜，不出现浏览分类', (tester) async {
    await pumpView(
      tester,
      hotWords: HotWords(
        loader: () async => <String, List<String>>{
          'qq': <String>['QQ热榜词'],
        },
      ),
    );
    await settle(tester);

    expect(find.text('热门搜索'), findsOneWidget);
    expect(find.text('浏览分类'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('search-source-picker')));
    await tester.pumpAndSettle();
    expect(find.text('浏览分类'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('search-source-option-QQ音乐')));
    await tester.pumpAndSettle();
    await settle(tester);

    expect(find.byType(SliverCategoryGrid), findsNothing);
    expect(find.text('浏览分类'), findsNothing);
    expect(find.text('QQ音乐热搜'), findsOneWidget);
    expect(find.text('QQ热榜词'), findsOneWidget);

    // 未聚焦空闲态显示关闭键；聚焦后切换为取消键，点取消仍停留在热搜页。
    await focus(tester);
    await tester.tap(find.byKey(const ValueKey('search-cancel-btn')));
    await tester.pumpAndSettle();
    expect(find.text('浏览分类'), findsNothing);
    expect(find.byType(SliverCategoryGrid), findsNothing);
    expect(find.text('QQ音乐热搜'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-close-btn')), findsOneWidget);
  });

  testWidgets('「全部」的综合热门不混 B 站视频热榜', (tester) async {
    await pumpView(
      tester,
      hotWords: HotWords(
        loader: () async => <String, List<String>>{
          'wy': <String>['网易榜一'],
          'bili': <String>['C罗宣布从葡萄牙国家队退役'],
        },
      ),
    );
    await settle(tester);
    await focus(tester);

    expect(find.text('热门搜索'), findsOneWidget);
    expect(find.text('网易榜一'), findsOneWidget);
    // B 站那份是视频热榜，不能出现在音乐搜索的热门里。
    expect(find.text('C罗宣布从葡萄牙国家队退役'), findsNothing);
  });

  testWidgets('热词取不回来时退到写死的那批歌手名，不留空标题', (tester) async {
    await pumpView(
      tester,
      hotWords: HotWords(loader: () async => const <String, List<String>>{}),
    );
    await settle(tester);
    await focus(tester);

    expect(find.text('热门搜索'), findsOneWidget);
    expect(find.text('周杰伦'), findsOneWidget);
  });
  testWidgets('历史搜索摆在热门下面：一排搜过的词，点一下填回搜索框并重搜', (tester) async {
    final asked = <String>[];
    await pumpView(
      tester,
      prefs: <String, Object>{
        'search.history.v1': <String>['稻香', '晴天'],
      },
      rowSearcher: (kind, keyword, sources) async {
        asked.add(keyword);
        return <MusicSearchRow>[songRow('$keyword-歌')];
      },
      hotWords: HotWords(loader: () async => const <String, List<String>>{}),
    );
    await settle(tester);
    await focus(tester);

    expect(find.text('历史搜索'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);
    // iOS 26 聚焦态：历史在上、热门在下（同一屏里 y 更小）。
    expect(
      tester.getTopLeft(find.text('历史搜索')).dy,
      lessThan(tester.getTopLeft(find.text('热门搜索')).dy),
    );

    await tester.tap(find.text('晴天'));
    await settle(tester);
    expect(asked, contains('晴天'));
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.controller.text, '晴天');
  });

  testWidgets('回车搜过的词进历史：新的在前，重复只留一条，落盘', (tester) async {
    await pumpView(
      tester,
      rowSearcher: (kind, keyword, sources) async => <MusicSearchRow>[
        songRow('$keyword-歌'),
      ],
      hotWords: HotWords(loader: () async => const <String, List<String>>{}),
    );

    Future<void> submit(String text) async {
      await type(tester, text);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settle(tester);
    }

    await submit('晴天');
    await submit('稻香');
    await submit('晴天');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('search.history.v1'), <String>['晴天', '稻香']);

    // 清空关键词仍保持聚焦，历史这时该摆在热门上面。
    await type(tester, '');
    expect(find.text('历史搜索'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);
  });

  testWidgets('点清空把历史和落盘一起抹掉，热门不动', (tester) async {
    await pumpView(
      tester,
      prefs: <String, Object>{
        'search.history.v1': <String>['稻香'],
      },
      hotWords: HotWords(loader: () async => const <String, List<String>>{}),
    );
    await settle(tester);
    await focus(tester);
    expect(find.text('历史搜索'), findsOneWidget);

    await tester.tap(find.text('清空'));
    await settle(tester);

    expect(find.text('历史搜索'), findsNothing);
    expect(find.text('热门搜索'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('search.history.v1'), isEmpty);
  });

  testWidgets('翻页失败保留原列表，点击重试只补同一页', (tester) async {
    final offsets = <int>[];
    await pumpView(
      tester,
      pagedSearcher: (kind, keyword, sources, limit, offset) async {
        offsets.add(offset);
        if (offsets.length == 2) throw Exception('offline');
        return [
          for (var i = 0; i < limit; i++) songRow('$keyword-${offset + i}'),
        ];
      },
    );
    await type(tester, '周杰伦');
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -4000));
    await tester.pump();
    await tester.tap(find.text('加载更多'));
    await settle(tester);
    expect(offsets, [0, 15]);
    expect(find.text('歌曲（15）', skipOffstage: false), findsOneWidget);
    await tester.tap(find.text('加载失败，点击重试'));
    await settle(tester);
    expect(offsets, [0, 15, 15]);
    expect(find.text('歌曲（30）', skipOffstage: false), findsOneWidget);
    expect(find.text('加载失败，点击重试'), findsNothing);
  });

  testWidgets('结果满一屏就摆「加载更多」：点一次真翻页（offset 前进一页）', (tester) async {
    final offsets = <int>[];
    await pumpView(
      tester,
      hotWords: HotWords(loader: () async => const <String, List<String>>{}),
      pagedSearcher: (kind, keyword, sources, limit, offset) async {
        offsets.add(offset);
        return <MusicSearchRow>[
          for (var i = 0; i < limit; i++) songRow('$keyword-${offset + i}'),
        ];
      },
    );
    await type(tester, '周杰伦');

    expect(offsets, <int>[0]);
    expect(find.text('歌曲（15）'), findsOneWidget);
    // 按钮在 15 行之后，先滚到底把它带进视口。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -4000));
    await tester.pump();
    expect(find.text('加载更多'), findsOneWidget);

    await tester.tap(find.text('加载更多'));
    await settle(tester);

    // 真分页：第二页 offset=15，结果**追加**成 30 条（不是加大 limit 重查）。
    expect(offsets, <int>[0, 15]);
    // 点完停在底部，标题已滚出视口：按建树结果找，不按可见性找。
    expect(find.text('歌曲（30）', skipOffstage: false), findsOneWidget);
  });
}

Widget _host(
  WidgetTester tester, {
  required AppState state,
  List<String>? opened,
  Future<List<MusicSearchRow>> Function(
    MusicSearchKind,
    String,
    List<MusicSearchSource>,
  )?
  rowSearcher,
  Future<List<RemoteBook>> Function(String keyword, String order)?
  biliSearcher,
  Future<void> Function(RemoteBook book)? onOpenRemote,
  Widget Function(BuildContext, String, void Function(String))? bookSurface,
  bool initialBookSurface = false,
  MusicSearchKind? initialKind,
  String? initialQuery,
  HotWords? hotWords,
  Future<List<MusicSearchRow>> Function(
    MusicSearchKind,
    String,
    List<MusicSearchSource>,
    int,
    int,
  )?
  pagedSearcher,
}) {
  return LiquidGlassWidgets.wrap(
    theme: const GlassThemeData(
      light: GlassThemeVariant.minimal,
      dark: GlassThemeVariant.minimal,
    ),
    child: MaterialApp(
      home: MusicSearchView(
        state: state,
        onOpenBook: (id) async => opened?.add(id),
        onOpenPlaylist: (pl) {},
        onClose: () {},
        rowSearcher: rowSearcher,
        biliSearcher: biliSearcher,
        onOpenRemote: onOpenRemote,
        bookSurface: bookSurface,
        initialBookSurface: initialBookSurface,
        initialKind: initialKind,
        initialQuery: initialQuery,
        hotWords: hotWords,
        pagedSearcher: pagedSearcher,
      ),
    ),
  );
}

