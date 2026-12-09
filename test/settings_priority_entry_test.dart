import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 「音源优先级」这一页是从「音源管理」的「音乐音源」组进去的：入口、
/// 标题、返回键三者缺一个，用户就找不到它（或者进去退不出来）。
///
/// 测试用默认 SourceRouter 带内置音乐兜底（kuwo.music），沿用兼容场景：
/// 行尾显示「扩展音源优先 / 内置线路优先」，页内保留切换开关。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('扩展区有音源优先级入口，点进去是那一页，开关能拨回去', (tester) async {
    final state = AppState();
    final player = PlayerService(state);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsView(
            state: state,
            palette: CoverPalette.fallback,
            player: player,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 音源管理收进二级页之后，先从目录进这一组，入口才在那一页里。
    await tester.dragUntilVisible(
      find.text('音源管理').last,
      find.byType(CustomScrollView),
      const Offset(0, -160),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('音源管理').last);
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('音源优先级'),
      find.byType(CustomScrollView),
      const Offset(0, -160),
    );
    await tester.pumpAndSettle();
    // 音源页只保留「音乐音源」一组（扩展音源 / 智能换源 / 音源优先级）。
    expect(find.text('音乐音源'), findsOneWidget);
    for (final removed in <String>[
      '听书源',
      '自建媒体库',
      '可用性检测',
      '听书播放线路',
      '音源检测',
    ]) {
      expect(find.text(removed), findsNothing, reason: removed);
    }
    expect(find.text('扩展音源优先'), findsOneWidget);

    await tester.tap(find.text('音源优先级'));
    await tester.pumpAndSettle();

    // 页内标题与返回键：早先深层页共用目录页的 key，标题会漏成「设置」。
    expect(find.text('音源优先级'), findsOneWidget);
    expect(find.text('优先使用扩展音源'), findsOneWidget);
    expect(tester.widget<IosSwitch>(find.byType(IosSwitch)).value, isTrue);

    await tester.tap(find.text('优先使用扩展音源'));
    await tester.pumpAndSettle();
    expect(state.scriptsFirst, isFalse);
    expect(player.sources.scriptsFirst, isFalse);

    // 退回「音源管理」页后，行尾跟着变成「内置线路优先」。
    await tester.tap(find.bySemanticsLabel('返回设置'));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('音源优先级'),
      find.byType(CustomScrollView),
      const Offset(0, -160),
    );
    await tester.pumpAndSettle();
    expect(find.text('内置线路优先'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
  });
}
