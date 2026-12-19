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

  testWidgets('有内置音乐兜底时开关一拨：state 落盘、路由器当场换顺序', (tester) async {
    final state = AppState();
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraSpecs: <SourceSpec>[
        _spec('kuwo.music'),
        _spec('${kLxSpecPrefix}wy', priority: 10),
      ],
    );
    await tester.pumpWidget(_host(state, router));

    expect(find.text('优先使用扩展音源'), findsOneWidget);
    expect(tester.widget<IosSwitch>(find.byType(IosSwitch)).value, isTrue);

    // 开关本身由 IgnorePointer 包裹，整行负责接收开关位置的点击。
    await tester.tapAt(tester.getCenter(find.byType(IosSwitch)));
    await tester.pumpAndSettle();

    expect(tester.widget<IosSwitch>(find.byType(IosSwitch)).value, isFalse);
    expect(state.scriptsFirst, isFalse);
    expect(router.scriptsFirst, isFalse);
    expect(router.order().first.id, 'kuwo.music');
  });

  testWidgets('无内置音乐兜底时隐藏优先开关，预览只列音乐线路', (tester) async {
    final state = AppState();
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraSpecs: <SourceSpec>[
        _spec('${kLxSpecPrefix}wy', priority: 10),
        _spec('echo'),
        _spec('subsonic'),
      ],
    );
    await tester.pumpWidget(_host(state, router));

    expect(find.text('优先使用扩展音源'), findsNothing);
    expect(find.byType(IosSwitch), findsNothing);
    expect(find.text('扩展音源顺序'), findsOneWidget);
    expect(find.text('test·lx-wy'), findsOneWidget);
    expect(find.text('test·echo'), findsNothing);
    expect(find.text('test·subsonic'), findsNothing);
  });

  testWidgets('无音乐线路时预览给出引导空态', (tester) async {
    final state = AppState();
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraSpecs: <SourceSpec>[_spec('echo')],
    );
    await tester.pumpWidget(_host(state, router));

    expect(find.text('暂无已启用的音乐音源'), findsOneWidget);
    expect(find.textContaining('去「扩展音源」导入或启用'), findsWidgets);
  });

  testWidgets('没有脚本时给出空态，链路段照实报头几条', (tester) async {
    final state = AppState();
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraSpecs: <SourceSpec>[_spec('kuwo.music', seed: 90)],
    );
    await tester.pumpWidget(_host(state, router));

    expect(find.text('还没有导入音乐扩展音源'), findsOneWidget);
    // spec.label = 平台·名字
    expect(find.text('test·kuwo.music'), findsOneWidget);
    // 顺位取过滤后实际尝试列表的 1-based 下标，不暴露内部种子权重。
    expect(find.textContaining('第 1 顺位'), findsOneWidget);
  });

  testWidgets('链路顺位按过滤后的实际顺序显示并随开关更新', (tester) async {
    final state = AppState();
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraSpecs: <SourceSpec>[
        _spec('kuwo.music', seed: 70),
        _spec('${kLxSpecPrefix}wy', priority: 10, seed: 10),
        _spec('echo'),
      ],
    );
    await tester.pumpWidget(_host(state, router));

    void checkRank(String name, int rank) {
      final row = find.ancestor(
        of: find.text(name),
        matching: find.byType(IosListRow),
      );
      expect(
        find.descendant(of: row, matching: find.textContaining('第 $rank 顺位')),
        findsOneWidget,
      );
    }

    checkRank('test·lx-wy', 1);
    checkRank('test·kuwo.music', 2);
    expect(find.text('未实测'), findsNWidgets(2));
    expect(find.textContaining('默认排第'), findsNothing);
    expect(find.textContaining('手动置顶'), findsNothing);
    expect(find.text('test·echo'), findsNothing);

    await tester.tapAt(tester.getCenter(find.byType(IosSwitch)));
    await tester.pumpAndSettle();

    checkRank('test·kuwo.music', 1);
    checkRank('test·lx-wy', 2);
  });

  testWidgets('窄屏与放大字体下链路文字自然换行不截断', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = AppState();
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraSpecs: <SourceSpec>[_spec('kuwo.music', seed: 90)],
    );
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 640),
          textScaler: TextScaler.linear(1.3),
        ),
        child: Scaffold(
          body: SingleChildScrollView(
            child: SourcePriorityPage(state: state, router: router),
          ),
        ),
      ),
    ));

    expect(find.text('第 1 顺位 · 未实测'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('test·kuwo.music')).maxLines,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('上移下移改的是脚本表顺序，也就是试链顺序', (tester) async {
    final state = AppState();
    state.markLxScripts(<LxScript>[_script(_rawA), _script(_rawB)]);
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraSpecs: <SourceSpec>[_spec('kuwo.music')],
    );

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
