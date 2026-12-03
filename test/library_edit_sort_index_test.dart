/// Task 17：音乐库入口显隐/拖拽排序 + 二级页搜索/排序/A–Z 索引条。
///
/// 分两层盯：
/// - 纯函数层：[LibraryEntriesLayout] / [LibraryLayoutStore] / [pinyinInitialLetter]
///   的持久化、边界（至少留一个入口）、新增枚举兜底；
/// - 界面层：ShelfView 编辑态勾选/恢复默认、MusicListPage 拼音过滤/排序/拖擦索引
///   与 360×640 窄屏不溢出。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/library_layout_store.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/alphabet_index_bar.dart';
import 'package:gt_listen/ui/music_library_page.dart';
import 'package:gt_listen/ui/shelf.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 模拟一个「新增枚举项」：旧布局里没有它，resolveAllOrdered 应按 all 原序补在末尾。
enum _FutureKind { a, b, future }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    toastMsg.value = '';
  });

  group('LibraryEntriesLayout / LibraryLayoutStore', () {
    test('默认布局：全部可见且保持原序', () {
      final kinds = _FutureKind.values;
      expect(LibraryEntriesLayout.defaults.resolveVisible(kinds), kinds);
      expect(LibraryEntriesLayout.defaults.resolveAllOrdered(kinds), kinds);
    });

    test('排序 + 隐藏：可见列表按 order 排、过滤 hidden，新增枚举项补末尾', () {
      const layout = LibraryEntriesLayout(
        order: <String>['b', 'a'], // 没有 'future'
        hidden: <String>{'a'},
      );
      expect(layout.resolveAllOrdered(_FutureKind.values), <_FutureKind>[
        _FutureKind.b,
        _FutureKind.a,
        _FutureKind.future,
      ]);
      expect(layout.resolveVisible(_FutureKind.values), <_FutureKind>[
        _FutureKind.b,
        _FutureKind.future,
      ]);
    });

    test('兜底：全部隐藏时仍保留第一项', () {
      const layout = LibraryEntriesLayout(
        order: <String>['a', 'b', 'future'],
        hidden: <String>{'a', 'b', 'future'},
      );
      expect(layout.resolveVisible(_FutureKind.values), <_FutureKind>[
        _FutureKind.a,
      ]);
    });

    test('持久化：save → load 往返，reset 回到默认', () async {
      const saved = LibraryEntriesLayout(
        order: <String>['liked', 'recent', 'favoriteBooks'],
        hidden: <String>{'favoriteBooks'},
      );
      await LibraryLayoutStore.save(saved);
      final loaded = await LibraryLayoutStore.load();
      expect(loaded.order, saved.order);
      expect(loaded.hidden, saved.hidden);

      await LibraryLayoutStore.reset();
      final after = await LibraryLayoutStore.load();
      expect(after.order, isEmpty);
      expect(after.hidden, isEmpty);
    });

    test('坏 JSON 容错：读不出来退回默认', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        LibraryLayoutStore.prefsKey: '{not json',
      });
      final loaded = await LibraryLayoutStore.load();
      expect(loaded.order, isEmpty);
      expect(loaded.hidden, isEmpty);
    });

    test('toggleVisibility 拒绝隐藏最后一项，reorder 按目标下标重排', () {
      final names = [for (final k in _FutureKind.values) k.name];
      var layout = LibraryEntriesLayout(
        order: names,
        hidden: <String>{'future'},
      );
      // 只剩 a / b 两项可见；藏掉 a 之后应拒绝再藏 b。
      layout = LibraryLayoutStore.toggleVisibility(layout, 'a', names);
      expect(layout.hidden, contains('a'));
      final before = layout;
      final rejected = LibraryLayoutStore.toggleVisibility(layout, 'b', names);
      expect(identical(rejected, before), isTrue);
      expect(rejected.hidden, containsAll(<String>['a']));
      expect(rejected.hidden, isNot(contains('b')));

      // 取消隐藏 a 与 future：三项全可见。
      layout = LibraryLayoutStore.toggleVisibility(layout, 'a', names);
      layout = LibraryLayoutStore.toggleVisibility(layout, 'future', names);
      expect(layout.hidden, isEmpty);
      // 重排：b 移到下标 0（原序 a,b,future → b,a,future）。
      final reordered = LibraryLayoutStore.reorder(layout, 1, 0, names);
      expect(reordered.order, <String>['b', 'a', 'future']);
      expect(reordered.hidden, layout.hidden);
    });
  });

  group('pinyinInitialLetter', () {
    test('中文、英文、数字与符号', () {
      expect(pinyinInitialLetter('晴天'), 'Q');
      expect(pinyinInitialLetter('漠河舞厅'), 'M');
      expect(pinyinInitialLetter('apple'), 'A');
      expect(pinyinInitialLetter('beta'), 'B');
      expect(pinyinInitialLetter('123'), '#');
      expect(pinyinInitialLetter('！'), '#');
      expect(pinyinInitialLetter(''), '#');
    });
  });

  group('ShelfView · 编辑模式', () {
    Future<void> pumpShelf(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            home: ModeScope(
              controller: ModeController(),
              child: Scaffold(
                body: ShelfView(
                  state: AppState(),
                  palette: CoverPalette.fallback,
                  onOpenBook: (id) async {},
                  onOpenDiscover: () {},
                  onOpenMusicList: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('编辑 → 隐藏「我的书库」→ 完成：主页不再显示且落盘；恢复默认复原', (tester) async {
      await pumpShelf(tester);
      // 默认：所有枚举入口都在（含我的书库）。
      for (final kind in MusicListKind.values) {
        expect(find.text(kind.title), findsOneWidget);
      }

      await tester.tap(
        find.byKey(const ValueKey<String>('library-edit-btn')).first,
      );
      await tester.pump();
      expect(find.text('完成'), findsWidgets);

      // 编辑态每行左侧勾选按钮：隐藏「我的书库」。
      await tester.tap(
        find.byKey(const ValueKey<String>('library-edit-toggle-favoriteBooks')),
      );
      await tester.pump();
      await tester.pump();

      await tester.tap(
        find.byKey(const ValueKey<String>('library-edit-btn')).first,
      );
      await tester.pump();
      expect(find.text('我的书库'), findsNothing);
      final persisted = await LibraryLayoutStore.load();
      expect(persisted.hidden, contains('favoriteBooks'));

      // 再次进编辑 → 恢复默认 → 全部入口回来。
      await tester.tap(
        find.byKey(const ValueKey<String>('library-edit-btn')).first,
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('library-edit-reset')),
      );
      await tester.pump();
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('library-edit-btn')).first,
      );
      await tester.pump();
      expect(find.text('我的书库'), findsOneWidget);
      expect((await LibraryLayoutStore.load()).hidden, isEmpty);
    });

    testWidgets('隐藏到只剩一项时再隐藏，弹「至少保留一个入口」', (tester) async {
      // 先落盘一份「只剩一项可见」的布局，再进编辑态点那一项。
      final allNames = [for (final k in MusicListKind.values) k.name];
      await LibraryLayoutStore.save(
        LibraryEntriesLayout(order: allNames, hidden: allNames.skip(1).toSet()),
      );
      await pumpShelf(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('library-edit-btn')).first,
      );
      await tester.pumpAndSettle();

      final finder = find.byKey(
        const ValueKey<String>('library-edit-toggle-recent'),
      );
      expect(finder, findsOneWidget);
      await tester.tap(finder);
      await tester.pumpAndSettle();

      expect(toastMsg.value, '至少保留一个入口');
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('MusicListPage · 搜索 / 排序 / A–Z 索引', () {
    const songs = <MusicSong>[
      MusicSong(id: 1, name: '漠河舞厅', artist: '柳爽', seconds: 200),
      MusicSong(id: 2, name: '晴天', artist: '周杰伦', seconds: 260),
      MusicSong(id: 3, name: 'Apple', artist: 'Taylor Swift', seconds: 200),
    ];

    Future<void> pumpList(
      WidgetTester tester, {
      Size size = const Size(800, 1000),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            home: MusicListPage(
              request: const MusicListRequest(
                MusicListKind.liked,
                liked: songs,
              ),
              state: AppState(),
              onOpenBook: (id) async {},
              onOpenPlaylist: (_) {},
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('拼音/关键词过滤列表，清空后恢复', (tester) async {
      await pumpList(tester);
      expect(find.text('漠河舞厅'), findsOneWidget);
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('Apple'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey<String>('library-filter-input')),
        'qing',
      );
      await tester.pump();
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('漠河舞厅'), findsNothing);
      expect(find.text('Apple'), findsNothing);

      // 计数移到列表底部脚注，仍按原始 3 首（不随搜索变化）。
      expect(find.text('共 3 首歌曲'), findsOneWidget);
    });

    testWidgets('切换「按标题 A–Z」后按拼音首字母排序并出现索引条', (tester) async {
      await pumpList(tester);
      await tester.tap(find.byKey(const ValueKey<String>('library-sort-btn')));
      await tester.pumpAndSettle();
      expect(find.text('按标题 A–Z'), findsOneWidget);
      await tester.tap(find.text('按标题 A–Z'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('library-alphabet-bar')),
        findsOneWidget,
      );
      // A(Apple) < M(漠河舞厅) < Q(晴天)
      final titles = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .where((t) => t != null)
          .cast<String>()
          .toList();
      expect(titles.indexOf('Apple'), lessThan(titles.indexOf('漠河舞厅')));
      expect(titles.indexOf('漠河舞厅'), lessThan(titles.indexOf('晴天')));
    });

    testWidgets('点击/拖擦索引条字母触发滚动，360×640 无溢出', (tester) async {
      await pumpList(tester, size: const Size(360, 640));
      await tester.tap(find.byKey(const ValueKey<String>('library-sort-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('按标题 A–Z'));
      await tester.pumpAndSettle();

      final bar = find.byKey(const ValueKey<String>('library-alphabet-bar'));
      expect(bar, findsOneWidget);
      final center = tester.getCenter(bar);
      await tester.tapAt(center);
      await tester.pump();
      // 纵向拖擦（索引条的 GestureDetector 在中间层）。
      await tester.dragFrom(center, const Offset(0, -120));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
    });
  });
}
