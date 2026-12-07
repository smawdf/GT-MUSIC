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
    expect(find.text('应用内置默认规则'), findsOneWidget);
    expect(find.text('1 条'), findsOneWidget);
    expect(find.text('echo.example.com'), findsOneWidget);
    // 规则来的那条链路要能被一眼认出来。
    expect(find.text('规则'), findsOneWidget);
    expect(find.text('回声-r1'), findsOneWidget);
    // 所有听书链路（写死 + 规则）都在清单里，音乐 / 自建库链路不混入。
    final listenCount = router.specs
        .where(
          (s) =>
              !s.id.startsWith(kLxSpecPrefix) &&
              s.id != 'subsonic' &&
              s.id != 'kuwo.music',
        )
        .length;
    expect(find.text('听书线路（共 $listenCount 条）'), findsOneWidget);
    expect(
      find.textContaining('用于有声书与评书播放'),
      findsNWidgets(2),
    );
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
    expect(find.textContaining('听书线路（共 '), findsOneWidget);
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

    expect(find.text('云端同步规则（已缓存在本地）'), findsOneWidget);
    expect(find.textContaining('白名单外的 evil.example.com'), findsOneWidget);
  });

  testWidgets('一条链路都没有时清单照实报 0 条', (tester) async {
    final router = SourceRouter(customSpecs: const <SourceSpec>[]);
    await pumpPage(
      tester,
      SourceRulesPage(router: router, rules: SourceRuleSet.empty),
    );

    expect(find.text('听书线路（共 0 条）'), findsOneWidget);
    expect(find.text('暂无可用听书线路'), findsOneWidget);
  });

  testWidgets('体检判死的链路不再摆出来，清单注明隐藏条数', (tester) async {
    final router = SourceRouter();
    // 内置音乐兜底即便被判死也只影响音乐页；听书清单里不能出现它。
    final dead = router.specs.firstWhere((s) => s.id == 'kuwo.music');
    await pumpPage(
      tester,
      SourceRulesPage(
        router: router,
        rules: SourceRuleSet.empty,
        deadSourceIds: <String>{dead.id},
      ),
    );

    // 被判死的是内置音乐兜底：听书页完全看不到它，且隐藏数仍为 0。
    expect(find.text(dead.name), findsNothing);
    final listenCount = router.specs.where(
      (s) =>
          !s.id.startsWith(kLxSpecPrefix) &&
          s.id != 'subsonic' &&
          s.id != 'kuwo.music',
    ).length;
    expect(find.text('听书线路（共 $listenCount 条）'), findsOneWidget);
    expect(find.textContaining('已隐藏'), findsNothing);

    // 换一条真正的听书线路被判死：清单照实隐藏并注明条数。
    // 挑名字唯一的链路（「备用镜像」），避免和酷我畅听的「主线路」重名干扰断言。
    final listenDead = router.specs.firstWhere(
      (s) => s.id == 'mekui.mirror',
    );
    await pumpPage(
      tester,
      SourceRulesPage(
        key: const ValueKey('listen-dead'),
        router: router,
        rules: SourceRuleSet.empty,
        deadSourceIds: <String>{listenDead.id},
      ),
    );
    expect(find.text(listenDead.name), findsNothing);
    expect(
      find.text('听书线路（共 ${listenCount - 1} 条 · 已隐藏 1 条从未成功）'),
      findsOneWidget,
    );
    expect(find.textContaining('已隐藏 1 条试过多次'), findsOneWidget);
  });
}
