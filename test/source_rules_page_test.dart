import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/source_rules.dart';
import 'package:gt_listen/ui/source_rules_page.dart';

/// 音源链路面板是排错页：它摆的必须是运行时真值（链路清单、规则版本、
/// 白名单、装载告警），而不是一段写死的文案。
void main() {
  SourceRule rule(String id) => SourceRule(
    id: id,
    platform: 'echo',
    name: '回声-$id',
    desc: '规则来的链路',
    url: 'https://echo.example.com/api?id={rid}',
    seed: 12,
  );

  Future<void> pumpPage(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );
    await tester.pump();
  }

  testWidgets('规则源卡片照实报版本/来源/条数/白名单，并列出多出来的链路', (tester) async {
    final router = SourceRouter(extraRules: [rule('r1')]);
    await pumpPage(
      tester,
      SourceRulesPage(
        router: router,
        rules: SourceRuleSet(
          [rule('r1')],
          const <String>[],
          version: 2,
          hosts: const <String>['echo.example.com'],
        ),
      ),
    );

    expect(find.text('规则源'), findsOneWidget);
    expect(find.text('v2'), findsOneWidget);
    expect(find.text('随包资产 assets/sources/rules.json'), findsOneWidget);
    expect(find.text('1 条'), findsOneWidget);
    expect(find.text('echo.example.com'), findsOneWidget);
    // 规则来的那条链路要能被一眼认出来。
    expect(find.text('规则'), findsOneWidget);
    expect(find.text('回声-r1'), findsOneWidget);
    // 所有链路（写死 + 规则）都在清单里。
    expect(find.text('链路（共 ${router.specs.length} 条）'), findsOneWidget);
  });

  testWidgets('没有规则源时整张「规则源」卡收起，只留链路清单', (tester) async {
    final router = SourceRouter();
    await pumpPage(
      tester,
      SourceRulesPage(router: router, rules: SourceRuleSet.empty),
    );

    // 没有规则时版本/来源/白名单全是噪音，整段不摆。
    expect(find.text('规则源'), findsNothing);
    expect(find.text('未声明（远程规则一律不采用）'), findsNothing);
    expect(find.text('v0'), findsNothing);
    expect(find.text('规则'), findsNothing);
    expect(find.textContaining('链路（共 '), findsOneWidget);
  });

  testWidgets('装载告警照实显示（远程投毒/写错字段都会落在这里）', (tester) async {
    final router = SourceRouter();
    await pumpPage(
      tester,
      SourceRulesPage(
        router: router,
        rules: SourceRuleSet(
          const <SourceRule>[],
          const <String>['规则 r9 指向白名单外的 evil.example.com'],
          version: 3,
          remote: true,
          hosts: const <String>['echo.example.com'],
        ),
      ),
    );

    expect(find.text('远程下发（已缓存到 SharedPreferences）'), findsOneWidget);
    expect(find.textContaining('白名单外的 evil.example.com'), findsOneWidget);
  });

  testWidgets('一条链路都没有时清单照实报 0 条', (tester) async {
    final router = SourceRouter(customSpecs: const <SourceSpec>[]);
    await pumpPage(
      tester,
      SourceRulesPage(router: router, rules: SourceRuleSet.empty),
    );

    expect(find.text('链路（共 0 条）'), findsOneWidget);
  });

  testWidgets('体检判死的链路不再摆出来，清单注明隐藏条数', (tester) async {
    final router = SourceRouter();
    final dead = router.specs.first;
    await pumpPage(
      tester,
      SourceRulesPage(
        router: router,
        rules: SourceRuleSet.empty,
        deadSourceIds: <String>{dead.id},
      ),
    );

    expect(find.text(dead.name), findsNothing);
    expect(
      find.text('链路（共 ${router.specs.length - 1} 条 · 已隐藏 1 条从未成功）'),
      findsOneWidget,
    );
    expect(find.textContaining('已隐藏 1 条试过多次'), findsOneWidget);
  });
}
