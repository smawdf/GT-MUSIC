import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/source.dart';

/// 优先级的第一层是明示：社区脚本先试还是内置先试。
///
/// 这一层压过学来的权重，所以测的不是「成功率算得对不对」，而是「开关一动，
/// order() 的第一条就换人」。
void main() {
  SourceSpec spec(String id, {int priority = 0, int seed = 50}) => SourceSpec(
    id: id,
    platform: 'test',
    name: id,
    desc: '测试链路',
    seed: seed,
    priority: priority,
    fetch: (rid) async => 'http://cdn.test/$rid',
  );

  SourceRouter routerWith({int builtinSeed = 90}) => SourceRouter(
    customSpecs: const <SourceSpec>[],
    extraSpecs: <SourceSpec>[
      // 内置链路：种子更大（同权时它会先），但明示优先级是 0。
      spec('builtin', seed: builtinSeed),
      // 社区脚本：装配处给的明示优先级是 10（见 lib/lx_source.dart）。
      spec('${kLxSpecPrefix}wy', priority: 10, seed: 20),
    ],
  );

  test('默认脚本优先：明示优先级压过种子', () {
    final router = routerWith();
    expect(router.scriptsFirst, isTrue);
    expect(router.order().first.id, '${kLxSpecPrefix}wy');
  });

  test('关掉「脚本优先」后脚本沉到兜底位，但仍在候选里', () {
    final router = routerWith()..setScriptsFirst(false);
    final order = router.order();
    expect(order.first.id, 'builtin');
    // 只是换先后，不是把脚本踢出调度：关掉之后它排在最后。
    expect(order.last.id, '${kLxSpecPrefix}wy');
    expect(order.length, 2);
  });

  test('开关来回拨两次回到原样，且不影响非脚本链路的相对顺序', () {
    final router = routerWith();
    final before = router.order().map((s) => s.id).toList();
    router
      ..setScriptsFirst(false)
      ..setScriptsFirst(true);
    expect(router.order().map((s) => s.id).toList(), before);
  });

  test('同时有多条脚本时，降级不改变它们彼此的先后（顺序由脚本表决定）', () {
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraSpecs: <SourceSpec>[
        spec('builtin'),
        // 两条脚本种子不同，同权时按种子排出稳定先后。
        spec('${kLxSpecPrefix}wy', priority: 10, seed: 20),
        spec('${kLxSpecPrefix}tx', priority: 10, seed: 18),
      ],
    );
    final scripts = <String>['${kLxSpecPrefix}wy', '${kLxSpecPrefix}tx'];
    expect(router.order().map((s) => s.id).toList(), <String>[
      ...scripts,
      'builtin',
    ]);
    router.setScriptsFirst(false);
    final demoted = router.order().map((s) => s.id).toList();
    expect(demoted.first, 'builtin');
    expect(demoted.sublist(1), scripts);
  });
}
