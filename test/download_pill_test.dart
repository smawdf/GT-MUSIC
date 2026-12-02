import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/downloads.dart';
import 'package:gt_listen/ui/download_pill.dart';

void main() {
  DownloadTask task() => DownloadTask(bookId: 'b1', title: '某本书')
    ..total = 10
    ..done = 4
    ..bytes = 46 * 1024 * 1024
    ..prepared = true
    ..running = true;

  testWidgets('胶囊写清进度与体积，排队还有几条挂 +N', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: DownloadBadge(
              task: task(),
              more: 1,
              dark: false,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );

    expect(find.text('正在下载 · 4/10 · 46 MB'), findsOneWidget);
    expect(find.text(' +1'), findsOneWidget);

    await tester.tap(find.byType(DownloadBadge));
    expect(taps, 1);
  });

  testWidgets('清点没完时不假装百分比（转圈），且没有排队就不挂 +N', (tester) async {
    final t = DownloadTask(bookId: 'b2', title: '还在清点')..running = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: DownloadBadge(task: t, more: 0, dark: true, onTap: () {}),
          ),
        ),
      ),
    );

    expect(find.text('正在下载 · 准备中…'), findsOneWidget);
    expect(find.textContaining('+'), findsNothing);
    final bar = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(bar.value, isNull);
  });
}
