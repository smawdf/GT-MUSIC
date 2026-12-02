/// Task 39（Batch D2）：搜索页 Apple Music 升级。
///
/// 覆盖：最佳结果首卡、即时联想、内联取消键、行内滑动/上下文菜单、HUD 化、
/// 最近搜索单条删除。纪律：不 pumpAndSettle、不 dispose player、
/// showToast 之后结尾 pump(const Duration(seconds: 3))。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/hot_words.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/ios/search_field.dart';
import 'package:gt_listen/ui/ios/swipe_track_row.dart';
import 'package:gt_listen/ui/music_search_view.dart';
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

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(EditableText), text);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  testWidgets('最近搜索：单条删除只抹一条并落盘，清空仍在', (tester) async {
    await pumpView(
      tester,
      prefs: <String, Object>{
        'search.history.v1': <String>['稻香', '晴天', '夜曲'],
      },
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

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
    // 被挑中的那首只在最佳结果卡里出现一次，下面的列表已经跳过它。
    expect(
      find.descendant(
        of: find.byType(IosGroupedSliver),
        matching: find.text('晴天'),
      ),
      findsOneWidget,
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
