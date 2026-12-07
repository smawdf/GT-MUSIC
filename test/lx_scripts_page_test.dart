import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lx_script_store.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/lx_scripts_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _raw =
    '/* @name 测试源\n * @author 本地\n * @version 1.2.0\n */\n// body';

Widget _host(AppState state) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(child: LxScriptsPage(state: state)),
  ),
);

/// 导入后粘贴框会收起，再导一次要重新点开。
Future<void> _pasteAndImport(WidgetTester tester, String raw) async {
  if (find.byType(TextField).evaluate().isEmpty) {
    await tester.tap(find.text('就地粘贴'));
    await tester.pumpAndSettle();
  }
  await tester.enterText(find.byType(TextField), raw);
  await tester.tap(find.text('导入'));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 3));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('没有脚本时给出空态，导入后就变成一行可关可删的条目', (tester) async {
    final state = AppState();
    await tester.pumpWidget(_host(state));
    expect(find.text('还没有音乐扩展音源'), findsOneWidget);

    await _pasteAndImport(tester, _raw);

    expect(state.lxScripts.length, 1);
    expect(state.lxScripts.single.name, '测试源');
    expect(state.lxScripts.single.enabled, isTrue);
    expect(find.text('测试源'), findsOneWidget);
    expect(find.text('还没有音乐扩展音源'), findsNothing);
    // 副标题报身份，不报「已导入」之类的一次性消息。
    expect(find.text('v1.2.0 · 本地'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('同一条脚本再导一次是升级，不是变成两条', (tester) async {
    final state = AppState();
    await tester.pumpWidget(_host(state));
    await _pasteAndImport(tester, _raw);
    await _pasteAndImport(tester, _raw.replaceFirst('// body', '// body v2'));

    expect(state.lxScripts.length, 1);
    expect(state.lxScripts.single.raw, contains('// body v2'));
  });

  testWidgets('开关与删除都落在 state 上，并落盘', (tester) async {
    final state = AppState();
    await tester.pumpWidget(_host(state));
    await _pasteAndImport(tester, _raw);

    // 页面现在比 600dp 的默认视口长（导入 / 测试与维护两组动作 + 已导入清单），
    // 开关与删除键都在首屏之下：先滚进视野，否则 tap 会落在屏幕外。
    await tester.ensureVisible(find.byType(IosSwitch));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(IosSwitch));
    await tester.pumpAndSettle();
    expect(state.lxScripts.single.enabled, isFalse);
    expect(find.text('v1.2.0 · 本地 · 已关闭'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('set.lxScripts') ?? '';
    expect(saved, contains('测试源'));
    expect(LxScriptStore.decode(saved).single.enabled, isFalse);

    // 删除要先过一道确认表（脚本删了本机没有副本）。
    await tester.ensureVisible(find.byIcon(AppIcons.delete));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(AppIcons.delete));
    await tester.pumpAndSettle();
    expect(find.text('删除《测试源》？'), findsOneWidget);
    expect(state.lxScripts.length, 1);

    await tester.tap(find.text('删除脚本'));
    await tester.pumpAndSettle();
    expect(state.lxScripts, isEmpty);
    expect(find.text('还没有音乐扩展音源'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
  });
}
