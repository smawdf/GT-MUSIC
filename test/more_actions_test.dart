import 'package:flutter/material.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/more_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 播放页「更多操作」表的契约。
///
/// 这张表最怕的不是画错，而是「看着齐全、点了不动」：行序存不下来、排序方式
/// 只改了内存、可点的行其实没有回调。都得有测试锁住。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('行序（纯函数）', () {
    test('常用优先：按 frequency 降序，同分保持声明顺序', () {
      final order = resolveMoreOrder(MoreSortOrder.frequency, const <String>[]);
      expect(order, const <MoreAction>[
        MoreAction.queue,
        MoreAction.source,
        MoreAction.addToPlaylist,
        MoreAction.info,
        MoreAction.lyric,
        MoreAction.sleep,
        MoreAction.copy,
        MoreAction.favorite,
        MoreAction.close,
      ]);
    });

    test('低风险优先：按 risk 升序，容易误触的沉到末尾', () {
      final order = resolveMoreOrder(MoreSortOrder.risk, const <String>[]);
      expect(order, const <MoreAction>[
        MoreAction.info,
        MoreAction.lyric,
        MoreAction.queue,
        MoreAction.addToPlaylist,
        MoreAction.sleep,
        MoreAction.copy,
        MoreAction.source,
        MoreAction.favorite,
        MoreAction.close,
      ]);
      expect(order.last, MoreAction.close);
    });

    test('自定义顺序：先按存下的顺序，没登记的按声明顺序补在后面', () {
      final order = resolveMoreOrder(MoreSortOrder.custom, const <String>[
        'close',
        'sleep',
      ]);
      expect(order.take(2), const <MoreAction>[
        MoreAction.close,
        MoreAction.sleep,
      ]);
      // 补全后仍是完整集合，一行不少。
      expect(order.length, MoreAction.values.length);
      expect(order.toSet().length, MoreAction.values.length);
    });

    test('自定义顺序里的脏数据：认不出的 id 丢弃、重复的只留一次', () {
      final order = resolveMoreOrder(MoreSortOrder.custom, const <String>[
        'ghost',
        'sleep',
        'sleep',
        'queue',
      ]);
      expect(order.take(2), const <MoreAction>[
        MoreAction.sleep,
        MoreAction.queue,
      ]);
      expect(order.length, MoreAction.values.length);
    });

    test('盘上的排序方式认不出来时退回常用优先', () {
      expect(MoreSortOrder.parse('nope'), MoreSortOrder.frequency);
      expect(MoreSortOrder.parse(null), MoreSortOrder.frequency);
      expect(MoreSortOrder.parse('custom'), MoreSortOrder.custom);
    });
  });

  group('写盘', () {
    test('排序方式与自定义顺序都能跨实例读回', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.markMoreSort('custom');
      state.markMoreOrder(<String>['close', 'queue']);
      await Future<void>.delayed(Duration.zero);

      final again = AppState();
      await again.loadSettings();
      expect(again.moreSort, 'custom');
      expect(again.moreOrder, <String>['close', 'queue']);
    });

    test('默认是常用优先、空自定义顺序', () {
      final state = AppState();
      expect(state.moreSort, 'frequency');
      expect(state.moreOrder, isEmpty);
    });

    test('同样的顺序再存一次不重复写盘（不通知）', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.markMoreOrder(<String>['close']);
      var notified = 0;
      state.addListener(() => notified++);
      state.markMoreOrder(<String>['close']);
      expect(notified, 0);
    });
  });

  group('表', () {
    testWidgets('每一行都在，标题是「更多操作」', (tester) async {
      await _pump(tester, sleepLabel: '25 分钟');
      expect(find.text('更多操作'), findsOneWidget);
      for (final a in MoreAction.values) {
        final label = a.label;
        expect(find.text(label), findsOneWidget, reason: '缺了「$label」这一行');
      }
      // 音源行带副标、定时行带当前值。
      expect(find.text('网易云音乐'), findsOneWidget);
      expect(find.text('25 分钟'), findsOneWidget);
    });

    testWidgets('点一行：表关掉，动作交回调用方', (tester) async {
      final picked = await _pump(tester);
      await tester.tap(find.text('歌曲信息'));
      await tester.pumpAndSettle();
      expect(picked, <MoreAction>[MoreAction.info]);
      expect(find.text('更多操作'), findsNothing);
    });

    testWidgets('收藏态：行文案变成「取消收藏」并回调 favorite', (tester) async {
      final picked = await _pump(tester, liked: true);
      expect(find.text('取消收藏'), findsOneWidget);
      await tester.tap(find.text('取消收藏'));
      await tester.pumpAndSettle();
      expect(picked, <MoreAction>[MoreAction.favorite]);
    });

    testWidgets('音源行不可点时点不动：不回调、表还在', (tester) async {
      final picked = await _pump(tester, canRun: (a) => a != MoreAction.source);
      await tester.tap(find.text('音源'));
      await tester.pumpAndSettle();
      expect(picked, isEmpty);
      expect(find.text('更多操作'), findsOneWidget);
    });

    testWidgets('排序菜单选「低风险优先」：行序立刻换、并回调 onSort', (tester) async {
      final sorts = <MoreSortOrder>[];
      await _pump(tester, onSort: sorts.add);
      await tester.tap(find.byIcon(AppIcons.swapVert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('低风险优先').last);
      await tester.pumpAndSettle();
      expect(sorts, <MoreSortOrder>[MoreSortOrder.risk]);
      expect(
        resolveMoreOrder(MoreSortOrder.risk, const <String>[]).first,
        MoreAction.info,
      );
    });

    testWidgets('调整顺序：进入编辑态，点完成把当前行序记成自定义', (tester) async {
      final orders = <List<MoreAction>>[];
      final sorts = <MoreSortOrder>[];
      await _pump(tester, onSort: sorts.add, onCustomOrder: orders.add);
      await tester.tap(find.byIcon(AppIcons.swapVert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('调整顺序'));
      await tester.pumpAndSettle();
      expect(find.text('完成'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(
        orders.single,
        resolveMoreOrder(MoreSortOrder.frequency, const []),
      );
      expect(sorts, <MoreSortOrder>[MoreSortOrder.custom]);
    });

    testWidgets('定时关闭行没在计时时不留当前值', (tester) async {
      await _pump(tester);
      expect(find.text('定时关闭'), findsOneWidget);
      expect(find.textContaining('分钟'), findsNothing);
    });
  });

  group('歌曲信息表', () {
    testWidgets('逐行画出标签与值，空值画成「—」', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SongInfoSheet(
              dark: false,
              rows: const <String, String>{
                '标题': '晴天',
                '歌手': '周杰伦',
                '资源 ID': '',
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('歌曲信息'), findsOneWidget);
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('周杰伦'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
    });
  });
}

/// 起一个按钮 → 打开表的最小宿主，返回被点到的动作。
Future<List<MoreAction>> _pump(
  WidgetTester tester, {
  bool liked = false,
  String? sleepLabel,
  bool Function(MoreAction action)? canRun,
  ValueChanged<MoreSortOrder>? onSort,
  ValueChanged<List<MoreAction>>? onCustomOrder,
}) async {
  tester.view.physicalSize = const Size(400, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final picked = <MoreAction>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: TextButton(
              onPressed: () => showMoreActionsSheet(
                context: ctx,
                dark: false,
                sortOrder: MoreSortOrder.frequency,
                customOrder: const <String>[],
                liked: liked,
                sourceLabel: '网易云音乐',
                sleepLabel: sleepLabel,
                canRun: canRun,
                onPick: picked.add,
                onSort: onSort ?? (_) {},
                onCustomOrder: onCustomOrder ?? (_) {},
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return picked;
}
