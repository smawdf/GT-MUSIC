import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/ios/subpage_stack.dart';

/// Issue #8：设置页那套 `root → group → deep` 的 Tab 内推入栈。
///
/// 这一组用例钉四件事：
/// 1. 推入时顶层页从右侧 100% 滑到 0，底层页同步 -28% 视差左移；
/// 2. 退出是独立 ease-out，顶层页向右滑走、底层页滑回来；
/// 3. 顶层页的左边缘右滑跟手返回（甩过阈值才提交）；
/// 4. **父页全程挂载**：不是顶层时进 Offstage 而不是被销毁，
///    父页的滚动位置原样保留 —— 这是「零 1 帧透明闪烁」的硬前提。
void main() {
  const Size screen = Size(390, 844);

  const Key rootKey = ValueKey<String>('page-root');
  const Key groupKey = ValueKey<String>('page-group');
  const Key deepKey = ValueKey<String>('page-deep');

  List<IosSubpageEntry> pages(int depth) => <IosSubpageEntry>[
    IosSubpageEntry(
      id: 'root',
      builder: (_) => const _ScrollablePage(key: rootKey, label: 'root'),
    ),
    if (depth >= 2)
      const IosSubpageEntry(
        id: 'group',
        builder: _groupPage,
      ),
    if (depth >= 3)
      const IosSubpageEntry(
        id: 'deep',
        builder: _deepPage,
      ),
  ];

  Finder onstage(Key key) => find.byKey(key);
  Finder mounted(Key key) => find.byKey(key, skipOffstage: false);

  /// 页面左缘的全局 x（含栈的平移）。
  ///
  /// 必须带 `skipOffstage: false`：被盖住的父页在栈里是 Offstage（不画、不参与
  /// 命中），但仍然**在树上并且已经布局**，量它才是「父页挂载着」的证据。
  double leftOf(WidgetTester tester, Key key) =>
      tester.getTopLeft(find.byKey(key, skipOffstage: false)).dx;

  testWidgets('退场落地复用父页，新配置仍能刷新同一页', (tester) async {
    var builds = 0;
    IosSubpageEntry root(String title) => IosSubpageEntry(
      id: 'root',
      builder: (_) {
        builds++;
        return Text(title);
      },
    );
    Widget host(List<IosSubpageEntry> entries) => MaterialApp(
      home: IosSubpageStack(pages: entries, onPop: () {}),
    );

    final parent = root('目录');
    await tester.pumpWidget(host([parent, pages(2).last]));
    await tester.pumpWidget(host([parent]));
    await tester.pumpAndSettle();
    expect(find.text('目录'), findsOneWidget);
    expect(builds, 1);
    await tester.pumpWidget(host([root('新版目录')]));
    expect(find.text('新版目录'), findsOneWidget);
    expect(builds, 2);
  });

  testWidgets('推入：顶层页从右滑入，底层页 -28% 视差左移并压暗', (tester) async {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var depth = 1;
    late StateSetter setHost;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: screen),
          child: StatefulBuilder(
            builder: (context, setState) {
              setHost = setState;
              return IosSubpageStack(
                pages: pages(depth),
                onPop: () => setState(() => depth--),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    expect(onstage(groupKey), findsNothing);
    expect(leftOf(tester, rootKey), 0);

    setHost(() => depth = 2);
    await tester.pump();

    // 动画第一帧：顶层页还在右侧屏外，底层页已经开始左移。
    expect(leftOf(tester, groupKey), closeTo(screen.width, 1.0));
    expect(leftOf(tester, rootKey), closeTo(0, 1.0));

    // 动画中途：顶层页在屏内，底层页按 28% 比例左移（视差跟手）。
    await tester.pump(const Duration(milliseconds: 175));
    final double topMid = leftOf(tester, groupKey);
    final double underMid = leftOf(tester, rootKey);
    expect(topMid, greaterThan(0));
    expect(topMid, lessThan(screen.width));
    expect(underMid, lessThan(0));
    expect(underMid, greaterThan(-0.28 * screen.width - 1));
    // 底层页露出时叠着的那层暗遮罩在场。
    expect(
      find.byKey(const ValueKey<String>('ios-subpage-dim-root')),
      findsOneWidget,
    );

    await tester.pumpAndSettle();

    // 落位：顶层页贴左，底层页稳稳停在 -28%，并整体让位（Offstage）。
    expect(leftOf(tester, groupKey), closeTo(0, 0.5));
    expect(leftOf(tester, rootKey), closeTo(-0.28 * screen.width, 0.5));
    expect(onstage(rootKey), findsNothing, reason: '被盖住的父页不该还参与命中和绘制');
    expect(mounted(rootKey), findsOneWidget, reason: '父页必须仍然挂载，不能销毁');
  });

  testWidgets('退出：顶层页独立 ease-out 向右滑走，父页滑回原位且立刻可用', (tester) async {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var depth = 2;
    late StateSetter setHost;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: screen),
          child: StatefulBuilder(
            builder: (context, setState) {
              setHost = setState;
              return IosSubpageStack(
                pages: pages(depth),
                onPop: () => setState(() => depth--),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(leftOf(tester, groupKey), closeTo(0, 0.5));

    setHost(() => depth = 1);
    await tester.pump();

    // 退出第一帧：父页从 -28% 开始往回滑，顶层页还没动。
    expect(leftOf(tester, rootKey), closeTo(-0.28 * screen.width, 1));
    expect(leftOf(tester, groupKey), closeTo(0, 1));

    await tester.pump(const Duration(milliseconds: 120));
    final double leaving = leftOf(tester, groupKey);
    final double returning = leftOf(tester, rootKey);
    expect(leaving, greaterThan(0), reason: '退出的顶层页必须向右滑走');
    expect(leaving, lessThan(screen.width));
    expect(returning, greaterThan(-0.28 * screen.width));
    expect(returning, lessThan(0));

    await tester.pumpAndSettle();
    expect(leftOf(tester, rootKey), closeTo(0, 0.5));
    expect(mounted(groupKey), findsNothing, reason: '退出动画播完后这一页才销毁');
  });

  testWidgets('三层：root → group → deep，更深层的祖先页一律让位', (tester) async {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var depth = 2;
    late StateSetter setHost;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: screen),
          child: StatefulBuilder(
            builder: (context, setState) {
              setHost = setState;
              return IosSubpageStack(
                pages: pages(depth),
                onPop: () => setState(() => depth--),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    setHost(() => depth = 3);
    await tester.pumpAndSettle();

    expect(leftOf(tester, deepKey), closeTo(0, 0.5));
    // 相邻页（group）在视差槽位，更深的 root 完全让位但仍在树上。
    expect(leftOf(tester, groupKey), closeTo(-0.28 * screen.width, 0.5));
    expect(onstage(rootKey), findsNothing);
    expect(mounted(rootKey), findsOneWidget);
    expect(mounted(groupKey), findsOneWidget);
    expect(mounted(deepKey), findsOneWidget);

    // 连按两次返回：一次退一层。
    setHost(() => depth = 2);
    await tester.pumpAndSettle();
    expect(leftOf(tester, groupKey), closeTo(0, 0.5));
    expect(mounted(deepKey), findsNothing);
  });

  testWidgets('左边缘右滑跟手：底层页同步滑回，甩过阈值才提交 onPop', (tester) async {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var depth = 2;
    var pops = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: screen),
          child: StatefulBuilder(
            builder: (context, setState) {
              return IosSubpageStack(
                pages: pages(depth),
                onPop: () {
                  pops++;
                  setState(() => depth--);
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(leftOf(tester, rootKey), closeTo(-0.28 * screen.width, 0.5));

    // 从最左侧 8dp 起手往右拖 25% 屏宽：只跟手，不提交。
    var gesture = await tester.startGesture(const Offset(8, 400));
    const double travel = 0.25 * 390;
    for (var i = 1; i <= 10; i++) {
      await gesture.moveTo(Offset(8 + travel * i / 10, 400));
      await tester.pump(const Duration(milliseconds: 16));
    }

    final double topDragged = leftOf(tester, groupKey);
    final double underDragged = leftOf(tester, rootKey);
    // 手势识别器会先吃掉 kTouchSlop(18dp) 才认成横向拖动，所以页面位移比
    // 手指少一截：这里只要求「跟着手走」，不苛求逐像素相等。
    expect(
      topDragged,
      inInclusiveRange(travel - 30, travel + 1),
      reason: '顶层页跟手位移应近似等于拖动距离',
    );
    expect(
      underDragged,
      greaterThan(-0.28 * screen.width + 1),
      reason: '底层页必须跟着往右滑回来',
    );
    expect(underDragged, lessThan(0));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(pops, 0, reason: '只拖 25% 应该回弹');
    expect(leftOf(tester, groupKey), closeTo(0, 0.5));
    expect(leftOf(tester, rootKey), closeTo(-0.28 * screen.width, 0.5));

    // 再拖 60% 屏宽：过阈值 → 提交返回。
    gesture = await tester.startGesture(const Offset(8, 400));
    for (var i = 1; i <= 12; i++) {
      await gesture.moveTo(Offset(8 + 0.6 * 390 * i / 12, 400));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(pops, 1);
    expect(leftOf(tester, rootKey), closeTo(0, 0.5));
    expect(mounted(groupKey), findsNothing);
  });

  testWidgets('推入动画没播完就要退出：顺着当前进度平滑反向，不硬切', (tester) async {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var depth = 1;
    late StateSetter setHost;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: screen),
          child: StatefulBuilder(
            builder: (context, setState) {
              setHost = setState;
              return IosSubpageStack(
                pages: pages(depth),
                onPop: () => setState(() => depth--),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    setHost(() => depth = 2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    final double midway = leftOf(tester, groupKey);
    expect(midway, greaterThan(0));
    expect(midway, lessThan(screen.width));

    // 推入还没播完，宿主就要求退出。
    setHost(() => depth = 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final double reversing = leftOf(tester, groupKey);
    expect(
      reversing,
      greaterThan(0),
      reason: '不许瞬移回 0（那是硬切），要继续往右滑出去',
    );
    expect(tester.takeException(), isNull);

    await tester.pumpAndSettle();
    expect(leftOf(tester, rootKey), closeTo(0, 0.5));
    expect(mounted(groupKey), findsNothing);
  });

  testWidgets('父页滚动位置原样保留：推入 → 退出一趟，偏移与内容位置都不动', (tester) async {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var depth = 1;
    late StateSetter setHost;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: screen),
          child: StatefulBuilder(
            builder: (context, setState) {
              setHost = setState;
              return IosSubpageStack(
                pages: pages(depth),
                onPop: () => setState(() => depth--),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    double offset() => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byKey(rootKey, skipOffstage: false),
            matching: find.byType(Scrollable, skipOffstage: false),
            skipOffstage: false,
          ),
        )
        .position
        .pixels;

    await tester.drag(find.byKey(rootKey), const Offset(0, -220));
    await tester.pumpAndSettle();
    final double before = offset();
    expect(before, greaterThan(100), reason: '先真的滚一段，否则下面比的是 0');

    setHost(() => depth = 2);
    await tester.pumpAndSettle();
    expect(offset(), closeTo(before, 0.01), reason: '父页被盖住时也不许重置偏移');

    setHost(() => depth = 1);
    await tester.pumpAndSettle();
    expect(offset(), closeTo(before, 0.01), reason: '退回父页时偏移必须原样还在');
  });

  testWidgets('每个子页槽位都套 RepaintBoundary，且落在位移内侧（350ms 只平移位图）', (
    tester,
  ) async {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var depth = 2;
    late StateSetter setHost;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: screen),
          child: StatefulBuilder(
            builder: (context, setState) {
              setHost = setState;
              return IosSubpageStack(
                pages: pages(depth),
                onPop: () => setState(() => depth--),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    final rootBoundary = find.byKey(
      const ValueKey<String>('ios-subpage-boundary-root'),
      skipOffstage: false,
    );
    final groupBoundary = find.byKey(
      const ValueKey<String>('ios-subpage-boundary-group'),
      skipOffstage: false,
    );
    expect(rootBoundary, findsOneWidget);
    expect(groupBoundary, findsOneWidget);

    // 关键结构：Transform.translate → RepaintBoundary → 页面。
    // 反过来（位移套在位图外面）就等于每帧重绘子页，等于白加这一层。
    expect(
      find.ancestor(of: groupBoundary, matching: find.byType(Transform)),
      findsWidgets,
      reason: 'RepaintBoundary 必须在 Transform 的内侧',
    );

    // 推入过程中位图跟着 Transform 走：RepaintBoundary 的全局位置同步位移，
    // 说明这 350ms 里变的是「层的偏移」，不是「重画出来的内容」。
    final double atRest = tester.getTopLeft(groupBoundary).dx;
    setHost(() => depth = 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      tester.getTopLeft(groupBoundary).dx,
      greaterThan(atRest),
      reason: '退出时整页（含它的位图边界）一起被 Transform 推走',
    );
    await tester.pumpAndSettle();
  });

  testWidgets('非根层垫不透明画布：透底叠影消失，根页不受影响', (tester) async {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const Color paper = Color(0xFF102030);
    var depth = 1;
    late StateSetter setHost;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: screen),
          child: StatefulBuilder(
            builder: (context, setState) {
              setHost = setState;
              return IosSubpageStack(
                pages: pages(depth),
                onPop: () => setState(() => depth--),
                pageDecoration: const BoxDecoration(color: paper),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    // 根页自己就是纸面上的内容，不额外垫一层。
    expect(
      find.byKey(
        const ValueKey<String>('ios-subpage-canvas-root'),
        skipOffstage: false,
      ),
      findsNothing,
    );

    setHost(() => depth = 2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    final canvas = find.byKey(
      const ValueKey<String>('ios-subpage-canvas-group'),
      skipOffstage: false,
    );
    expect(canvas, findsOneWidget, reason: '二级页必须有不透明背板');
    final decoration =
        tester.widget<DecoratedBox>(canvas).decoration as BoxDecoration;
    expect(decoration.color, paper);
    expect(decoration.color!.a, 1.0, reason: '背板必须完全不透明');

    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('page-group')), findsOneWidget);
  });
}

Widget _groupPage(BuildContext context) =>
    const _ScrollablePage(key: ValueKey<String>('page-group'), label: 'group');

Widget _deepPage(BuildContext context) =>
    const _ScrollablePage(key: ValueKey<String>('page-deep'), label: 'deep');

/// 一页带滚动的内容：用来验证「父页滚动位置原样保留」。
class _ScrollablePage extends StatelessWidget {
  const _ScrollablePage({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.white,
      child: ListView.builder(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        itemCount: 40,
        itemBuilder: (context, i) => SizedBox(
          height: 60,
          child: Center(child: Text('$label-$i')),
        ),
      ),
    );
  }
}
