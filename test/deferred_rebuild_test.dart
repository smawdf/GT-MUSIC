import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/deferred_rebuild.dart';

void main() {
  testWidgets('形变期间收到通知只记账，形变结束补一次重建', (tester) async {
    final source = ValueNotifier<int>(0);
    final defer = ValueNotifier<bool>(false);
    addTearDown(source.dispose);
    addTearDown(defer.dispose);
    var builds = 0;

    await tester.pumpWidget(
      DeferredRebuild(
        listenable: source,
        defer: defer,
        builder: (context) {
          builds += 1;
          return Text('${source.value}', textDirection: TextDirection.ltr);
        },
      ),
    );
    expect(builds, 1);

    // 静止时和 ListenableBuilder 一样：通知即重建。
    source.value = 1;
    await tester.pump();
    expect(builds, 2);
    expect(find.text('1'), findsOneWidget);

    // 形变中：通知一律攒着，画面停住。
    defer.value = true;
    source.value = 2;
    source.value = 3;
    await tester.pump();
    expect(builds, 2);
    expect(find.text('1'), findsOneWidget);

    // 形变结束：补一帧，而且是最后那次的值（中间的不必逐帧补）。
    defer.value = false;
    await tester.pump();
    expect(builds, 3);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('形变中没有任何通知时，结束后不会白重建一次', (tester) async {
    final source = ValueNotifier<int>(0);
    final defer = ValueNotifier<bool>(false);
    addTearDown(source.dispose);
    addTearDown(defer.dispose);
    var builds = 0;

    await tester.pumpWidget(
      DeferredRebuild(
        listenable: source,
        defer: defer,
        builder: (context) {
          builds += 1;
          return const SizedBox.shrink();
        },
      ),
    );
    expect(builds, 1);
    defer.value = true;
    await tester.pump();
    defer.value = false;
    await tester.pump();
    expect(builds, 1);
  });

  testWidgets('换 listenable 时把监听换过去，旧的不再触发重建', (tester) async {
    final a = ValueNotifier<int>(0);
    final b = ValueNotifier<int>(10);
    final defer = ValueNotifier<bool>(false);
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    addTearDown(defer.dispose);
    var builds = 0;

    Widget make(ValueNotifier<int> source) => DeferredRebuild(
      listenable: source,
      defer: defer,
      builder: (context) {
        builds += 1;
        return const SizedBox.shrink();
      },
    );

    await tester.pumpWidget(make(a));
    expect(builds, 1);
    await tester.pumpWidget(make(b));
    expect(builds, 2);
    a.value = 1; // 旧的已经摘掉了监听
    await tester.pump();
    expect(builds, 2);
    b.value = 11;
    await tester.pump();
    expect(builds, 3);
  });
}
