import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/common.dart';

/// 行级语义：标题与副标题必须读成一整句，尾部控件仍要能单独聚焦。
///
/// 这两条是相互拉扯的 —— 合并得太狠会把 trailing 的「更多」吞进整行标签里，
/// 读屏就再也点不到它；不合并则一行要听两遍文字、还要多划一次。这里把两头
/// 都钉死：一句话的标签存在，且「单独念标题」的节点不再存在。
void main() {
  testWidgets('FlatListRow 把标题与副标题合并成一个可点击的语义节点', (tester) async {
    final handle = tester.ensureSemantics();
    var taps = 0;
    var trailingTaps = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FlatListRow(
            title: '三侠剑',
            subtitle: '单田芳 · 共 400 回',
            onTap: () => taps++,
            showDivider: false,
            trailing: IconButton(
              tooltip: '更多',
              icon: const Icon(Icons.more_horiz),
              onPressed: () => trailingTaps++,
            ),
          ),
        ),
      ),
    );

    // 一整句
    expect(find.bySemanticsLabel('三侠剑，单田芳 · 共 400 回'), findsOneWidget);
    // 不再有「只念标题」的冗余节点
    expect(find.bySemanticsLabel(RegExp(r'^三侠剑$')), findsNothing);
    // 尾部控件没有被吞：点它只触发它自己，不连带触发整行
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pump();
    expect(trailingTaps, 1);
    expect(taps, 0);

    // 读屏双击整行 = 打开
    final node = tester.getSemantics(
      find.bySemanticsLabel('三侠剑，单田芳 · 共 400 回'),
    );
    final data = node.getSemanticsData();
    expect(data.flagsCollection.isButton, isTrue);
    // 读屏能激活它（双击 = 这个 tap 动作）
    expect(data.hasAction(SemanticsAction.tap), isTrue);

    // 手指点整行也照样触发
    await tester.tap(find.text('三侠剑'));
    await tester.pump();
    expect(taps, 1);

    handle.dispose();
  });

  testWidgets('没有 onTap 的行不冒充按钮', (tester) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FlatListRow(title: '风尘三侠', subtitle: '已听完', showDivider: false),
        ),
      ),
    );

    expect(find.bySemanticsLabel('风尘三侠，已听完'), findsOneWidget);
    final node = tester.getSemantics(find.bySemanticsLabel('风尘三侠，已听完'));
    final data = node.getSemanticsData();
    expect(data.flagsCollection.isButton, isFalse);
    expect(data.hasAction(SemanticsAction.tap), isFalse);

    handle.dispose();
  });
}
