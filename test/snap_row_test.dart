import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/snap_row.dart';

void main() {
  testWidgets('松手后吸附到整卡位：拖 -100 落在第 1 张（dx=16），不是半张', (tester) async {
    const card = 136.8;
    const step = card + 12;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 360,
              height: 120,
              child: SnapRow(
                height: 120,
                step: step,
                itemCount: 8,
                itemBuilder: (context, i) => SizedBox(
                  key: ValueKey<int>(i),
                  width: card,
                  child: Container(color: Colors.blue),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.drag(find.byType(ListView), const Offset(-100, 0));
    await tester.pumpAndSettle();

    // 吸附到第 1 张：它左缘应落在内容内距 16dp 上。若吸附没生效（历史 bug），
    // 会停在 81.17 的非整卡偏移，第 1 张左缘约 -51.6 —— 断言立刻红。
    final dx = tester.getTopLeft(find.byKey(const ValueKey<int>(1))).dx;
    expect(dx, closeTo(16, 0.6));
  });
}
