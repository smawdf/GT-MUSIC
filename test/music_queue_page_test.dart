import 'package:flutter/material.dart' hide RepeatMode;
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/music_queue_page.dart';

BookAudio makeSong(String id, String title, String artist) => BookAudio(
  id: id,
  albumId: 1,
  title: title,
  artist: artist,
  total: 1,
  cover: '',
  palette: null,
  episodes: [Episode(index: 1, rid: 'kw:$id', name: title, duration: 180)],
);

void main() {
  late AppState state;
  late PlayerService player;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    state = AppState();
    state.db['s1'] = makeSong('s1', '晴天', '周杰伦');
    state.db['s2'] = makeSong('s2', '七里香', '周杰伦');
    state.db['s3'] = makeSong('s3', '夜曲', '周杰伦');
    state.db['s4'] = makeSong('s4', '花海', '周杰伦');
    player = PlayerService(state);
  });

  Future<void> pumpQueue(
    WidgetTester tester, {
    Widget? currentHeader,
    Widget Function(BuildContext, double)? headerBuilder,
    ValueChanged<double>? onHeaderOffsetChanged,
    ValueChanged<QueueItem>? onPlayItem,
    ScrollController? scrollController,
    bool revealCurrentOnOpen = false,
    double viewportHeight = 650,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: viewportHeight,
            child: MusicQueuePage(
              state: state,
              player: player,
              currentHeader: currentHeader,
              headerBuilder: headerBuilder,
              onHeaderOffsetChanged: onHeaderOffsetChanged,
              onPlayItem: onPlayItem,
              scrollController: scrollController,
              revealCurrentOnOpen: revealCurrentOnOpen,
              queueTitle: '我的周杰伦歌单',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('空队列展示空态与模式控制', (tester) async {
    double? reportedOffset;
    await pumpQueue(tester, onHeaderOffsetChanged: (v) => reportedOffset = v);

    expect(find.text('待播清单是空的'), findsOneWidget);
    expect(find.text(AmLayout.upcomingLabel(0)), findsOneWidget);
    expect(reportedOffset, 0.0);

    // 随机播放切换
    expect(state.queue.shuffle, isFalse);
    await tester.tap(find.byIcon(AppIcons.shuffle));
    await tester.pumpAndSettle();
    expect(state.queue.shuffle, isTrue);

    // 循环模式切换
    expect(state.queue.repeat, RepeatMode.all);
    await tester.tap(find.byIcon(AppIcons.repeat));
    await tester.pumpAndSettle();
    expect(state.queue.repeat, RepeatMode.one);
  });

  testWidgets(
    'duplicate upcoming song is removable and targets its own occurrence',
    (tester) async {
      state.queue.setList(const [
        QueueItem('s1', 1),
        QueueItem('s1', 1),
        QueueItem('s2', 1),
      ]);
      QueueItem? chosen;
      await pumpQueue(tester, onPlayItem: (item) => chosen = item);
      final duplicate = find.byKey(const ValueKey('queue_s1#1#1'));
      expect(duplicate, findsOneWidget);
      final dismissible = find.descendant(
        of: duplicate,
        matching: find.byType(Dismissible),
      );
      expect(dismissible, findsOneWidget);
      await tester.tap(
        find.descendant(of: duplicate, matching: find.byType(InkWell)).first,
      );
      expect(identical(chosen, state.queue.items[1]), isTrue);
    },
  );

  testWidgets('currentHeader 插槽渲染并上报 signed offset', (tester) async {
    for (var i = 5; i <= 15; i++) {
      state.db['s$i'] = makeSong('s$i', '歌曲$i', '歌手$i');
    }
    state.queue.setList([
      for (var i = 1; i <= 15; i++) QueueItem('s$i', 1),
    ], startAt: 0);

    final scrollController = ScrollController();
    final offsets = <double>[];

    await pumpQueue(
      tester,
      currentHeader: const SizedBox(
        key: ValueKey('custom_header_widget'),
        child: Text('自定义头部插槽'),
      ),
      scrollController: scrollController,
      onHeaderOffsetChanged: (v) => offsets.add(v),
    );

    expect(find.byKey(const ValueKey('custom_header_widget')), findsOneWidget);
    expect(find.text('自定义头部插槽'), findsOneWidget);
    expect(offsets.isNotEmpty, isTrue);
    expect(offsets.first, 0.0);

    // 向下滚动 80 像素，头部 signed top 变负
    scrollController.jumpTo(80.0);
    await tester.pumpAndSettle();

    expect(offsets.last, closeTo(-80.0, 0.1));
  });

  testWidgets('历史区在 header 之上时，上报的 offset 把它的高度算进去', (tester) async {
    state.queue.setList([
      const QueueItem('s1', 1),
      const QueueItem('s2', 1),
      const QueueItem('s3', 1),
    ], startAt: 1);
    final reported = <double>[];
    await pumpQueue(tester, onHeaderOffsetChanged: (v) => reported.add(v));

    final historyHeight = tester
        .getSize(find.byKey(const ValueKey('music_queue_history')))
        .height;
    expect(historyHeight, greaterThan(0));
    // 滚动量为 0 时 header 还没贴到视口顶：它被「已播放」那一整段顶下去了，
    // 所以上报值等于历史区高度（此前是 0，共享封面于是浮在面板顶端压住标题）。
    expect(reported.last, closeTo(historyHeight, 0.5));
  });

  testWidgets('首次定位完成前只上报 0.0：不把播放页封面和标题往下拽', (tester) async {
    // Issue #11：队列挂载首帧里，header 其实被「已播放」整段顶下去了一截。
    // 如果这一帧就把 `历史高度` 报给父级，播放页顶部那颗共享封面和歌名会被
    // 向下猛拽一大段，下一帧定位完又弹回 0 —— 看起来就是「一打开队列标题就
    // 抽一下」。修法：`revealCurrentOnOpen` 的首次定位落位之前只报 0.0。
    for (var i = 5; i <= 18; i++) {
      state.db['s$i'] = makeSong('s$i', '歌曲$i', '歌手$i');
    }
    state.queue.setList([
      for (var i = 1; i <= 18; i++) QueueItem('s$i', 1),
    ], startAt: 8);

    final controller = ScrollController();
    final offsets = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 650,
            child: MusicQueuePage(
              state: state,
              player: player,
              scrollController: controller,
              revealCurrentOnOpen: true,
              onHeaderOffsetChanged: offsets.add,
            ),
          ),
        ),
      ),
    );

    // 第一帧：MeasureSize 已回报历史区高度，但 reveal 的 post-frame 还没跑。
    await tester.pump();
    expect(offsets, isNotEmpty);
    expect(
      offsets.every((v) => v.abs() < 0.001),
      isTrue,
      reason: '定位完成前不许把跳变值报出去（收到 $offsets）',
    );

    await tester.pumpAndSettle();
    final historyHeight = tester
        .getSize(find.byKey(const ValueKey('music_queue_history')))
        .height;
    expect(historyHeight, greaterThan(0));
    expect(controller.offset, closeTo(historyHeight, 1.0), reason: '已经滚到当前曲');
    expect(
      offsets.every((v) => v.abs() < 0.001),
      isTrue,
      reason: '全程没有「历史高度 → 0」的跳变（收到 $offsets）',
    );

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('打开时自动滚到当前曲：不从第 1 条历史开始', (tester) async {
    for (var i = 5; i <= 18; i++) {
      state.db['s$i'] = makeSong('s$i', '歌曲$i', '歌手$i');
    }
    state.queue.setList([
      for (var i = 1; i <= 18; i++) QueueItem('s$i', 1),
    ], startAt: 8);
    final controller = ScrollController();
    final offsets = <double>[];
    await pumpQueue(
      tester,
      scrollController: controller,
      revealCurrentOnOpen: true,
      onHeaderOffsetChanged: (v) => offsets.add(v),
    );
    final historyHeight = tester
        .getSize(find.byKey(const ValueKey('music_queue_history')))
        .height;
    expect(historyHeight, greaterThan(0));
    expect(controller.offset, closeTo(historyHeight, 1.0));
    expect(offsets.last, closeTo(0, 1.0), reason: '当前曲 header 应贴到视口顶部');
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('headerBuilder 支持透明度交接 offset 参数', (tester) async {
    state.queue.setList([
      const QueueItem('s1', 1),
      const QueueItem('s2', 1),
    ], startAt: 0);

    double passedOffset = 999.0;
    await pumpQueue(
      tester,
      headerBuilder: (context, offset) {
        passedOffset = offset;
        return Text('Offset: ${offset.toStringAsFixed(1)}');
      },
    );

    expect(find.text('Offset: 0.0'), findsOneWidget);
    expect(passedOffset, 0.0);
  });

  testWidgets('partial header settles but deep scrolling stays in place', (
    tester,
  ) async {
    for (var i = 5; i <= 20; i++) {
      state.db['s$i'] = makeSong('s$i', 'Song $i', 'Artist');
    }
    state.queue.setList([
      for (var i = 1; i <= 20; i++) QueueItem('s$i', 1),
    ], startAt: 0);
    final controller = ScrollController();
    await pumpQueue(tester, scrollController: controller);
    final scrollable = find.byType(Scrollable).first;

    await tester.timedDrag(
      scrollable,
      const Offset(0, -45),
      const Duration(seconds: 1),
    );
    await tester.pumpAndSettle();
    expect(controller.offset, closeTo(84, 0.5));

    await tester.timedDrag(
      scrollable,
      const Offset(0, 45),
      const Duration(seconds: 1),
    );
    await tester.pumpAndSettle();
    expect(controller.offset, closeTo(0, 0.5));

    controller.jumpTo(300);
    await tester.pumpAndSettle();
    await tester.timedDrag(
      scrollable,
      const Offset(0, -80),
      const Duration(seconds: 1),
    );
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(300));
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('当前/待播/历史区分明确且切歌回调正常触发', (tester) async {
    // 4 首歌，指针在 index 1（七里香）
    // 历史: s1（晴天）
    // 当前: s2（七里香）
    // 待播: s3（夜曲）、s4（花海）
    state.queue.setList([
      const QueueItem('s1', 1),
      const QueueItem('s2', 1),
      const QueueItem('s3', 1),
      const QueueItem('s4', 1),
    ], startAt: 1);

    QueueItem? playedItem;
    await pumpQueue(tester, onPlayItem: (item) => playedItem = item);

    // 区块标题验证
    expect(find.text('即将播放 · 2 首'), findsOneWidget);
    expect(find.text('来自 我的周杰伦歌单'), findsOneWidget);
    expect(find.text('已播放 · 1 首'), findsOneWidget);

    // 点击待播歌曲切歌
    await tester.tap(find.text('夜曲'));
    await tester.pumpAndSettle();
    expect(playedItem, const QueueItem('s3', 1));

    // 点击历史歌曲切歌
    playedItem = null;
    await tester.tap(find.text('晴天'));
    await tester.pumpAndSettle();
    expect(playedItem, const QueueItem('s1', 1));
  });

  testWidgets('长按待播行 → 贴着该行弹出「移除」菜单，选中后移出队列', (tester) async {
    state.queue.setList([
      const QueueItem('s1', 1),
      const QueueItem('s2', 1),
      const QueueItem('s3', 1),
    ], startAt: 0);
    await pumpQueue(tester);

    await tester.longPress(find.text('夜曲'));
    await tester.pumpAndSettle();
    expect(find.text('移除'), findsOneWidget);

    await tester.tap(find.text('移除'));
    await tester.pumpAndSettle();
    expect(state.queue.items.map((e) => e.bookId), <String>['s1', 's2']);
    expect(find.text('夜曲'), findsNothing);
    // showToast 挂了 2.1s 计时器，收尾前让它烧完。
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('当前正在播的那一行不吃长按菜单', (tester) async {
    state.queue.setList([
      const QueueItem('s1', 1),
      const QueueItem('s2', 1),
      const QueueItem('s3', 1),
    ], startAt: 1);
    await pumpQueue(tester);

    await tester.longPress(find.text('七里香'));
    await tester.pumpAndSettle();
    expect(find.text('移除'), findsNothing, reason: '当前曲目不许从长按菜单里删');
    expect(state.queue.items.length, 3);
  });

  testWidgets('清空待播仅移除后续曲目并保留当前曲', (tester) async {
    state.queue.setList([
      const QueueItem('s1', 1),
      const QueueItem('s2', 1),
      const QueueItem('s3', 1),
    ], startAt: 0);

    await pumpQueue(tester);
    expect(find.text('清空待播'), findsOneWidget);

    await tester.tap(find.text('清空待播'));
    await tester.pumpAndSettle();

    expect(state.queue.items.length, 1);
    expect(state.queue.current, const QueueItem('s1', 1));
    expect(find.text('没有即将播放的曲目'), findsOneWidget);
  });

  testWidgets('侧滑安全移除待播曲目', (tester) async {
    state.queue.setList([
      const QueueItem('s1', 1),
      const QueueItem('s2', 1),
      const QueueItem('s3', 1),
    ], startAt: 0);

    await pumpQueue(tester);

    // 侧滑 s2（七里香）
    final s2Row = find.text('七里香');
    expect(s2Row, findsOneWidget);

    await tester.drag(s2Row, const Offset(-400, 0));
    await tester.pumpAndSettle();

    expect(state.queue.items.length, 2);
    expect(state.queue.items.contains(const QueueItem('s2', 1)), isFalse);
    expect(state.queue.current, const QueueItem('s1', 1));
  });

  testWidgets('待播项目重排按下标正确映射', (tester) async {
    state.queue.setList([
      const QueueItem('s1', 1),
      const QueueItem('s2', 1),
      const QueueItem('s3', 1),
      const QueueItem('s4', 1),
    ], startAt: 1); // s2 是当前曲，s3 与 s4 是待播

    await pumpQueue(tester);

    // 直接验证 move 映射调用
    final reorderList = tester.widget<ReorderableListView>(
      find.byType(ReorderableListView),
    );
    // upcoming 中 0 (s3) 拖到 1 (s4 之后)
    reorderList.onReorderItem!(0, 1);
    await tester.pumpAndSettle();

    // 实际下标 startIndex = 2, from = 2, to = 3
    expect(state.queue.items[2], const QueueItem('s4', 1));
    expect(state.queue.items[3], const QueueItem('s3', 1));
    expect(state.queue.current, const QueueItem('s2', 1));
  });

  testWidgets('scrollController 在 null -> 外部 -> null 间切换正常监听', (tester) async {
    for (var i = 5; i <= 15; i++) {
      state.db['s$i'] = makeSong('s$i', '歌曲$i', '歌手$i');
    }
    state.queue.setList([
      for (var i = 1; i <= 15; i++) QueueItem('s$i', 1),
    ], startAt: 0);

    final extController = ScrollController();
    final reported = <double>[];

    // 1. 初始 controller 为 null
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 250,
            child: MusicQueuePage(
              state: state,
              scrollController: null,
              onHeaderOffsetChanged: (v) => reported.add(v),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 2. 切换为外部 controller
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 250,
            child: MusicQueuePage(
              state: state,
              scrollController: extController,
              onHeaderOffsetChanged: (v) => reported.add(v),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    extController.jumpTo(50.0);
    await tester.pumpAndSettle();
    expect(reported.last, closeTo(-50.0, 0.1));

    // 3. 再次切换回 null（使用内部 controller）
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 250,
            child: MusicQueuePage(
              state: state,
              scrollController: null,
              onHeaderOffsetChanged: (v) => reported.add(v),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    extController.dispose();
  });

  testWidgets('父级 ValueNotifier 先 dispose 时组件正常卸载不报错', (tester) async {
    final notifier = ValueNotifier<double>(0.0);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 250,
            child: MusicQueuePage(
              state: state,
              onHeaderOffsetChanged: (v) => notifier.value = v,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 模拟父级先销毁 notifier
    notifier.dispose();

    // 卸载 MusicQueuePage
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox())),
    );
    await tester.pumpAndSettle();
    // 无任何 A ValueNotifier was used after being disposed 错误
  });
}
