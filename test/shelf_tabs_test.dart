import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/shelf.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// 书库两档：历史 / 收藏 —— 且与播放页共用同一份 AppState。
void main() {
  BookAudio bookOf(String id, {String title = '白眉大侠'}) => BookAudio(
    id: id,
    albumId: 101176,
    title: title,
    artist: '单田芳',
    total: 320,
    cover: '',
    palette: null,
    episodes: List<Episode>.generate(
      320,
      (i) => Episode(
        index: i + 1,
        rid: '580137:${i + 1}',
        name: '$title${(i + 1).toString().padLeft(4, '0')}',
        duration: 1500,
      ),
    ),
  );

  Future<void> pumpShelf(
    WidgetTester tester,
    AppState state, {
    Future<bool> Function(String bookId)? onEnsureBook,
  }) async {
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
              onOpenBook: (id) async {},
              onOpenDiscover: () {},
              onEnsureBook: onEnsureBook,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('两档顺序是 历史 → 收藏，默认停在历史', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);
    await pumpShelf(tester, state);

    final labels = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .where((s) => s.startsWith('历史 (') || s.startsWith('收藏 ('))
        .toList();
    expect(labels, ['历史 (0)', '收藏 (0)']);
    // 默认档是历史：空态文案属于历史，不属于收藏。
    expect(find.text('暂无收听历史'), findsOneWidget);
    expect(find.text('还没有收藏的书'), findsNothing);
  });

  testWidgets('两档都空时各自给空态文案', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);
    await pumpShelf(tester, state);

    await tester.tap(find.textContaining('收藏 ('));
    await tester.pump();
    expect(find.text('还没有收藏的书'), findsOneWidget);
    expect(find.text('在播放页点一下 ❤️，书就收在这里'), findsOneWidget);
    expect(find.text('暂无收听历史'), findsNothing);
  });

  testWidgets('播放页收藏后，书库的「收藏」无需重建就同步出现', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);
    state.db['b1'] = bookOf('b1');
    await pumpShelf(tester, state);

    await tester.tap(find.textContaining('收藏 ('));
    await tester.pump();
    expect(find.text('白眉大侠'), findsNothing);

    // 播放页点 ❤️ 走的就是这一次 toggleFavOf —— 同一份 favs。
    state.toggleFavOf('b1');
    await tester.pump();
    expect(find.text('白眉大侠'), findsOneWidget);
    expect(find.text('320 回'), findsWidgets);
    expect(find.textContaining('收藏 (1)'), findsOneWidget);
  });

  testWidgets('收藏里只有 id 时，靠 onEnsureBook 把书补回来后网格才有内容', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);
    // 冷启动：收藏存下来了，但内存库里没有这本书。
    state.favs.add('k900');

    var calls = 0;
    await pumpShelf(
      tester,
      state,
      onEnsureBook: (id) async {
        calls++;
        state.adoptRemote(bookOf(id, title: '补回来的书'));
        return true;
      },
    );
    await tester.pump();
    expect(calls, 1);

    await tester.tap(find.textContaining('收藏 ('));
    await tester.pump();
    expect(find.text('补回来的书'), findsOneWidget);
  });

  testWidgets('没有注入 onEnsureBook 时，缺书的收藏不崩、数字照实显示', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);
    state.favs.add('k900');
    await pumpShelf(tester, state);

    await tester.tap(find.textContaining('收藏 ('));
    await tester.pump();
    expect(find.text('收藏 (1)'), findsOneWidget);
    expect(find.text('还没有收藏的书'), findsOneWidget);
  });

  testWidgets('补取失败的书，本次会话不再反复打网络', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);
    state.favs.add('k900');

    var calls = 0;
    await pumpShelf(
      tester,
      state,
      onEnsureBook: (id) async {
        calls++;
        return false;
      },
    );
    await tester.pump();
    expect(calls, 1);

    // 收藏页每帧都排一次补取：失败过的 id 不该让界面在重建时空转网络。
    state.notifyStateChanged();
    await tester.pump();
    await tester.pump();
    expect(calls, 1);
  });

  testWidgets('收藏过一天、运行时库换了内容：收藏页仍按快照画出这本书', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);
    state.db['k900'] = bookOf('k900');
    // 播放页点 ❤️：收藏本体与书目快照一起记下。
    state.toggleFavOf('k900');
    // 冷启动后的库：首页推荐换了一批，这本不在本次会话抓回来的书目里。
    state.db.clear();
    await pumpShelf(tester, state);

    await tester.tap(find.textContaining('收藏 ('));
    await tester.pump();
    expect(
      find.text('白眉大侠'),
      findsOneWidget,
      reason: '快照在，卡片就不该因为「没补回集表」而消失',
    );
    expect(find.text('320 回'), findsWidgets);
    expect(find.text('还没有收藏的书'), findsNothing);
  });
}
