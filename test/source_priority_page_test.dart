import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/source_priority_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _rawA = '/* @name 甲源\n * @author 本地\n */\n// a';
const String _rawB = '/* @name 乙源\n * @author 本地\n */\n// b';

LxScript _script(String raw) {
  final script = LxScript.parse(raw);
  expect(script, isNotNull);
  return script!;
}

SourceSpec _spec(String id, {int priority = 0, int seed = 50}) => SourceSpec(
  id: id,
  platform: 'test',
  name: id,
  desc: '测试链路',
  seed: seed,
  priority: priority,
  fetch: (rid) async => 'http://cdn.test/$rid',
);

Widget _host(AppState state, SourceRouter router) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: SourcePriorityPage(state: state, router: router),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('开关一拨：state 落盘、路由器当场换顺序', (tester) async {
    final state = AppState();
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraSpecs: <SourceSpec>[
        _spec('builtin'),
        _spec('${kLxSpecPrefix}wy', priority: 10),
      ],
    );
    await tester.pumpWidget(_host(state, router));

    expect(find.text('社区脚本优先'), findsOneWidget);
    expect(tester.widget<IosSwitch>(find.byType(IosSwitch)).value, isTrue);

    await tester.tap(find.byType(IosSwitch));
    await tester.pumpAndSettle();

    expect(tester.widget<IosSwitch>(find.byType(IosSwitch)).value, isFalse);
    expect(state.scriptsFirst, isFalse);
    expect(router.scriptsFirst, isFalse);
    expect(router.order().first.id, 'builtin');
  });

  testWidgets('没有脚本时给出空态，链路段照实报头几条', (tester) async {
    final state = AppState();
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraSpecs: <SourceSpec>[_spec('builtin', seed: 90)],
    );
    await tester.pumpWidget(_host(state, router));

    expect(find.text('还没有导入脚本'), findsOneWidget);
    // spec.label = 平台·名字
    expect(find.text('test·builtin'), findsOneWidget);
    // 内部术语换成用户能读懂的「默认顺序」。
    expect(find.textContaining('默认顺序 90'), findsOneWidget);
  });

  testWidgets('上移下移改的是脚本表顺序，也就是试链顺序', (tester) async {
    final state = AppState();
    state.markLxScripts(<LxScript>[_script(_rawA), _script(_rawB)]);
    final router = SourceRouter(customSpecs: const <SourceSpec>[]);

    await tester.pumpWidget(_host(state, router));
    expect(find.text('1. 甲源'), findsOneWidget);
    expect(find.text('2. 乙源'), findsOneWidget);

    // 第一行的下箭头（末行的下箭头是灰的，不可点）。
    await tester.tap(find.byIcon(CupertinoIcons.chevron_down).first);
    await tester.pumpAndSettle();

    expect(state.lxScripts.first.name, '乙源');
    expect(state.lxScripts.last.name, '甲源');
    expect(find.text('1. 乙源'), findsOneWidget);
    expect(find.text('2. 甲源'), findsOneWidget);

    await tester.tap(find.byIcon(CupertinoIcons.chevron_up).last);
    await tester.pumpAndSettle();
    expect(state.lxScripts.first.name, '甲源');
  });
}
