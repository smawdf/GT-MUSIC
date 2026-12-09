// Large B站 episode-list regressions: cache scan, catalog parse, and the two
// 500/1000-row sheets must stay virtual + ignore 200ms progress ticks.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/bili_catalog.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/music_queue_page.dart';
import 'package:gt_listen/ui/sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

const int _biliTotal = 1000;

BookAudio _biliBook({int total = _biliTotal, String id = 'b_bili_big'}) {
  return BookAudio(
    id: id,
    albumId: 9001,
    title: '白眉大侠 · 千回全集',
    artist: 'B站评书',
    total: total,
    cover: '',
    palette: null,
    episodes: [
      for (var i = 1; i <= total; i++)
        Episode(
          index: i,
          rid: 'bili:BVbig:$i',
          name: '第$i回 细说安良',
          duration: 1200,
        ),
    ],
  );
}

RemoteBook _remoteBook() => const RemoteBook(
  id: 'BVbig',
  title: '白眉大侠 · 千回全集',
  artist: 'B站评书',
  author: '',
  cover: '',
  desc: '',
  categoryId: '',
  sourceId: RemoteBook.bili,
);

Map<String, dynamic> _viewPayload({required bool reverse}) {
  final pages = <Map<String, dynamic>>[
    for (var i = 1; i <= _biliTotal; i++)
      {
        'cid': i,
        'part': '第${reverse ? _biliTotal + 1 - i : i}回 细说安良',
        'duration': 1200,
      },
  ];
  return {
    'bvid': 'BVbig',
    'title': '白眉大侠 · 千回全集',
    'pic': '//i0.hdslb.com/bfs/archive/big.jpg',
    'owner': {'name': 'B站评书'},
    'pages': pages,
  };
}

/// Counts builds of the enclosing subtree without adding any widgets that
/// could change layout/key finders in the pages under test.
class _BuildProbe extends StatefulWidget {
  const _BuildProbe({required this.counter, required this.child});

  final List<int> counter;
  final Widget child;

  @override
  State<_BuildProbe> createState() => _BuildProbeState();
}

class _BuildProbeState extends State<_BuildProbe> {
  @override
  Widget build(BuildContext context) {
    widget.counter[0]++;
    return widget.child;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AudioCache.readyRids 批量扫描', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('gt_bili_ready_');
      AudioCache.useDirectory(dir);
    });

    tearDown(() async {
      AudioCache.useDirectory(null);
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> writeDone(String bookId, String rid, {int? bytes}) async {
      bytes ??= AudioCache.minBytes + 1;
      final file = await AudioCache.fileFor(bookId, rid);
      await file.writeAsBytes(List<int>.filled(bytes, 1));
      await AudioCache.markDone(file);
    }

    test('空目录返回空集合', () async {
      expect(
        await AudioCache.readyRids('b1', const <String>['r1', 'r2']),
        isEmpty,
      );
    });

    test('只收当前书里 done + 体积达标的文件，漏下与太小都不算', () async {
      await writeDone('b1', 'ready');
      await writeDone('b1', 'small', bytes: 8);
      await writeDone('other', 'foreign');
      // 有文件但没 .done：半截，不算。
      final half = await AudioCache.fileFor('b1', 'half');
      await half.writeAsBytes(List<int>.filled(AudioCache.minBytes + 1, 1));

      final ready = await AudioCache.readyRids(
        'b1',
        const <String>['ready', 'small', 'half', 'foreign', 'missing'],
      );
      expect(ready, <String>{'ready'});
      expect(
        await AudioCache.readyRids('b1', const <String>['foreign']),
        isEmpty,
      );
    });
  });

  group('BiliCatalog.bookFromView 千集 payload', () {
    test('1000 集摊平，total / shownIndex / rid 全部对得上', () {
      final book = BiliCatalog.bookFromView(_remoteBook(), _viewPayload(
        reverse: false,
      ));
      expect(book.total, _biliTotal);
      expect(book.episodes, hasLength(_biliTotal));
      expect(book.episodes.first.shownIndex, 1);
      expect(book.episodes.last.shownIndex, _biliTotal);
      for (var i = 0; i < book.episodes.length; i += 100) {
        expect(book.episodes[i].index, i + 1);
        expect(book.episodes[i].shownIndex, i + 1);
        expect(book.episodes[i].rid, 'bili:BVbig:${i + 1}');
      }
    });

    test('倒序 payload 被摆正：首回仍是第 1 回', () {
      final book = BiliCatalog.bookFromView(_remoteBook(), _viewPayload(
        reverse: true,
      ));
      expect(book.total, _biliTotal);
      expect(book.episodes, hasLength(_biliTotal));
      expect(book.episodes.first.shownIndex, 1);
      expect(book.episodes.last.shownIndex, _biliTotal);
      expect(book.episodes.first.rid, 'bili:BVbig:$_biliTotal');
    });
  });

  group('EpisodeSheetContent 千集抽屉', () {
    late AppState state;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      state = AppState();
      state.db['b_bili_big'] = _biliBook();
      state.dbReady = true;
      state.setBook('b_bili_big');
      state.setEpisode(500);
    });

    Future<void> pumpSheet(WidgetTester tester, List<int> builds) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 600,
              child: _BuildProbe(
                counter: builds,
                child: EpisodeSheetContent(
                  state: state,
                  onPick: (_) {},
                  cachedProbe: (_, _) async => false,
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
    }

    testWidgets('打开 / 切倒序 / 切正序都只构建可见行，进度推进不重绘', (
      tester,
    ) async {
      final builds = <int>[0];
      await pumpSheet(tester, builds);
      expect(find.text('选集 · $_biliTotal'), findsOneWidget);
      // 1000 行全铺开会有 1000 个 FlatListRow；只可见的十几行才算虚拟化。
      final initialRows = find.byType(FlatListRow).evaluate().length;
      expect(initialRows, lessThan(40), reason: 'episode sheet must virtualize');

      // 内置「切换为倒序」按钮，不用改生产代码加测试后门。
      await tester.tap(find.bySemanticsLabel('切换为倒序'), warnIfMissed: false);
      await tester.pumpAndSettle();
      // 当前第 500 回：倒序列表里它排在第 501 位，切换后仍被定位到可见区。
      expect(find.text('第500回 细说安良'), findsWidgets);
      expect(find.byType(FlatListRow).evaluate().length, lessThan(40));

      await tester.tap(find.bySemanticsLabel('切换为正序'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('第500回 细说安良'), findsWidgets);
      expect(find.byType(FlatListRow).evaluate().length, lessThan(40));
      // 回次首尾仍按 1..1000 正确显示：直接查数据源而不是滚动到两端。
      expect(state.book('b_bili_big')!.episodes.first.shownIndex, 1);
      expect(state.book('b_bili_big')!.episodes.last.shownIndex, _biliTotal);

      // Prime duration once: the first markProgress legitimately notifies
      // structuralChanges (duration 0 -> 1200s); steady-state ticks must not.
      state.markProgress(Duration.zero, const Duration(seconds: 1200));
      await tester.pumpAndSettle();
      final before = builds[0];
      var structuralChanges = 0;
      void onStructural() => structuralChanges++;
      state.structuralChanges.addListener(onStructural);
      for (var i = 0; i < 10; i++) {
        state.markProgress(
          Duration(seconds: 100 + i),
          const Duration(seconds: 1200),
        );
      }
      state.structuralChanges.removeListener(onStructural);
      await tester.pumpAndSettle();
      expect(structuralChanges, 0, reason: 'markProgress must not notify structural changes');
      expect(builds[0], before, reason: 'progress ticks must not rebuild sheet');
      // Toggle toasts schedule a 2.1s dismiss timer; flush it so the test ends
      // without pending timers.
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  });

  group('MusicQueuePage 500 集队列', () {
    late AppState state;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      state = AppState();
      state.db['b_bili_big'] = _biliBook(total: 500, id: 'b_bili_500');
      state.dbReady = true;
      state.setBook('b_bili_500');
      state.setEpisode(300);
      state.queue.setList(
        [
          for (var i = 1; i <= 500; i++) QueueItem('b_bili_500', i),
        ],
        startAt: 299,
      );
    });

    testWidgets('第 300 回：历史行虚拟化，进度推进不重绘队列', (tester) async {
      final builds = <int>[0];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 600,
              child: _BuildProbe(
                counter: builds,
                child: MusicQueuePage(state: state),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final historyKeys = find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('history_'),
      );
      final historyCount = historyKeys.evaluate().length;
      expect(historyCount, greaterThan(0));
      expect(historyCount, lessThan(60), reason: '99+ history rows must virtualize');

      // Scroll back up into the middle of history: real rows must be there,
      // not a blank spacer left over from the old fixed-viewport trick.
      final scrollable = tester.widget<Scrollable>(find.byType(Scrollable).first);
      final controller = scrollable.controller!;
      controller.jumpTo(150 * AmLayout.queueRowHeight);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('history_b_bili_500#151#150')),
        findsOneWidget,
        reason: 'mid-history row 150 must render interactively',
      );
      expect(
        find.byKey(const ValueKey('history_b_bili_500#149#148')),
        findsOneWidget,
        reason: 'neighbouring mid-history rows must be built',
      );
      final midHistoryCount = historyKeys.evaluate().length;
      expect(midHistoryCount, lessThan(60), reason: 'mid-history window stays virtualized');
      controller.jumpTo(0);
      await tester.pump();

      final before = builds[0];
      for (var i = 0; i < 10; i++) {
        state.markProgress(
          Duration(seconds: 10 + i),
          const Duration(seconds: 1200),
        );
      }
      await tester.pumpAndSettle();
      expect(builds[0], before, reason: 'progress ticks must not rebuild queue');
    });
  });
}
