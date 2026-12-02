import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/confirm_sheet.dart';
import 'package:gt_listen/ui/data_page.dart';

/// 破坏性动作的确认表：点「取消」不改任何东西，点动作才真的执行。
///
/// 这张表存在的理由就是「一次点击换不回数据」（退出登录、清空历史、
/// 删脚本），所以测试只盯两件事：默认不执行、确认才执行。
void main() {
  Future<void> pumpHost(
    WidgetTester tester,
    void Function(bool) onResult,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  final ok = await confirmDestructive(
                    context,
                    title: '退出网易云？',
                    message: '退出后要登录才有的内容会从库里消失。',
                    action: '退出登录',
                  );
                  onResult(ok);
                },
                child: const Text('触发'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('点取消：返回 false，动作文案可见', (tester) async {
    var called = 0;
    bool? result;
    await pumpHost(tester, (ok) {
      called++;
      result = ok;
    });

    await tester.tap(find.text('触发'));
    await tester.pumpAndSettle();
    expect(find.text('退出网易云？'), findsOneWidget);
    expect(find.text('退出后要登录才有的内容会从库里消失。'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(called, 1);
    expect(result, isFalse);
  });

  testWidgets('点动作：返回 true', (tester) async {
    bool? result;
    await pumpHost(tester, (ok) => result = ok);

    await tester.tap(find.text('触发'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('清空收听历史：有数据时先弹确认，确认后才回调', (tester) async {
    var cleared = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClearHistoryRow(count: 7, onClear: () => cleared++),
        ),
      ),
    );

    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(find.text('清空收听历史？'), findsOneWidget);
    expect(cleared, 0);

    // 行标题也叫「清空收听历史」，表里的动作在 overlay 上，取最后一个。
    await tester.tap(find.text('清空收听历史').last);
    await tester.pumpAndSettle();
    expect(cleared, 1);
  });
}
