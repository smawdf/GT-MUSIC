import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/smart_failover.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/smart_failover_sheet.dart';

/// 「智能换源」设置面板：六分区渲染、两个降音质开关互斥、策略/平台调序、
/// 停用脚本不清平台指定、窄屏不溢出。
///
/// 面板本身不持有配置副本（所有改动直接写回 [AppState]），所以断言一律读
/// `state.smartFailover` / `state.lxScripts` —— 那才是真正落盘的东西。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState state;

  LxScript script(String id, String name, {bool enabled = true}) =>
      LxScript(id: id, name: name, raw: '', enabled: enabled);

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    state = AppState();
    state.markLxScripts(<LxScript>[
      script('s1', '脚本A'),
      script('s2', '脚本B'),
      script('s3', '脚本C'),
    ]);
  });

  /// 面板正文直接 pump（不必真的弹一层路由）：高一点让六个分区一次全建出来。
  Future<void> pumpSheet(
    WidgetTester tester, {
    Size size = const Size(420, 2400),
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        builder: textScale == 1.0
            ? null
            : (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(textScale)),
                child: child!,
              ),
        home: Scaffold(
          body: SmartFailoverSheet(state: state, dark: true),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 60));
  }

  Finder rowKey(String key) => find.byKey(ValueKey<String>(key));

  /// 某一行里那颗开关的当前值（读 widget 而不是看颜色）。
  bool switchOf(WidgetTester tester, String key) => tester
      .widget<IosSwitch>(
        find.descendant(of: rowKey(key), matching: find.byType(IosSwitch)),
      )
      .value;

  Finder iconIn(String key, IconData icon) =>
      find.descendant(of: rowKey(key), matching: find.byIcon(icon));

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.tap(rowKey(key));
    await tester.pump(const Duration(milliseconds: 220));
  }

  group('半透明毛玻璃弹窗：六分区渲染', () {
    testWidgets('六个分区标题、开关、序号行一个不少', (tester) async {
      await pumpSheet(tester);

      // 1) 策略 2) 策略执行顺序 3) 跨平台顺序
      // 4) 通知 5) 按音乐平台指定音源 6) 跨脚本顺序
      for (final header in const <String>[
        '策略',
        '策略执行顺序',
        '跨平台顺序',
        '通知',
        '按音乐平台指定音源',
        '扩展音源切换顺序',
      ]) {
        expect(
          find.text(header),
          findsOneWidget,
          reason: '缺少分区标题：$header',
        );
      }
      expect(find.text('智能换源'), findsOneWidget);

      // 策略区六个开关。
      for (final key in const <String>[
        'smart-enabled',
        'smart-to128k',
        'smart-stepdown',
        'smart-cross-script',
        'smart-cross-platform',
        'smart-auto-next',
      ]) {
        expect(
          find.descendant(of: rowKey(key), matching: find.byType(IosSwitch)),
          findsOneWidget,
          reason: '缺少开关：$key',
        );
      }

      // 通知区三个开关。
      for (final key in const <String>[
        'smart-notify-quality',
        'smart-notify-script',
        'smart-notify-autonext',
      ]) {
        expect(
          find.descendant(of: rowKey(key), matching: find.byType(IosSwitch)),
          findsOneWidget,
          reason: '缺少通知开关：$key',
        );
      }

      // 策略顺序三行、跨平台顺序五行、平台指定五行、脚本三行。
      for (final s in SmartFailoverConfig.defaultStrategyOrder) {
        expect(find.byKey(ValueKey<String>('smart-strategy-${s.id}')),
            findsOneWidget);
      }
      for (final p in SmartFailoverConfig.defaultPlatformOrder) {
        expect(find.byKey(ValueKey<String>('smart-platform-${p.id}')),
            findsOneWidget);
        expect(find.byKey(ValueKey<String>('smart-binding-${p.id}')),
            findsOneWidget);
      }
      for (final id in const <String>['s1', 's2', 's3']) {
        expect(find.byKey(ValueKey<String>('smart-script-$id')), findsOneWidget);
      }
      expect(find.text('脚本A'), findsOneWidget);
      expect(find.text('当前激活音源'), findsOneWidget);

      // 三个已启用脚本、没有停用态标签。
      expect(find.text('已停用'), findsNothing);
    });

    testWidgets('确认界面不含「赞助专属」字样', (tester) async {
      await pumpSheet(tester);
      expect(find.textContaining('赞助专属'), findsNothing);
      // 深色/浅色两套都要干净：只换 dark 参数，文案完全同源。
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.light),
          home: Scaffold(
            body: SmartFailoverSheet(state: state, dark: false),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.textContaining('赞助专属'), findsNothing);
    });
  });

  group('降音质：两个开关互斥', () {
    testWidgets('开启「降级到 128K」自动关掉「逐级降音质」，反之亦然', (tester) async {
      await pumpSheet(tester);

      // 出厂是逐级。
      expect(state.smartFailover.qualityMode, QualityFallbackMode.stepDown);
      expect(switchOf(tester, 'smart-stepdown'), isTrue);
      expect(switchOf(tester, 'smart-to128k'), isFalse);

      // 开「降级到 128K」→ 逐级自动关。
      await tapKey(tester, 'smart-to128k');
      expect(state.smartFailover.qualityMode, QualityFallbackMode.to128k);
      expect(switchOf(tester, 'smart-to128k'), isTrue);
      expect(switchOf(tester, 'smart-stepdown'), isFalse);

      // 开「逐级降音质」→ 128K 自动关。
      await tapKey(tester, 'smart-stepdown');
      expect(state.smartFailover.qualityMode, QualityFallbackMode.stepDown);
      expect(switchOf(tester, 'smart-stepdown'), isTrue);
      expect(switchOf(tester, 'smart-to128k'), isFalse);

      // 再点一次当前这个 → 两个都关（qualityMode = off）。
      await tapKey(tester, 'smart-stepdown');
      expect(state.smartFailover.qualityMode, QualityFallbackMode.off);
      expect(switchOf(tester, 'smart-stepdown'), isFalse);
      expect(switchOf(tester, 'smart-to128k'), isFalse);
      expect(state.smartFailover.downgradeEnabled, isFalse);
    });

    testWidgets('降音质开关会改写首行摘要文案', (tester) async {
      await pumpSheet(tester);
      expect(find.textContaining('逐级降低到 128K'), findsOneWidget);

      await tapKey(tester, 'smart-to128k');
      expect(find.textContaining('直接降级到 128K'), findsOneWidget);
      expect(find.textContaining('两种降级方式只能开启一个'), findsOneWidget);
    });
  });

  group('调序：策略顺序与跨平台顺序', () {
    testWidgets('策略 ↓/↑ 真的换位，并且立刻能编码回去', (tester) async {
      await pumpSheet(tester);
      expect(state.smartFailover.strategyOrder, <FallbackStrategy>[
        FallbackStrategy.crossPlatform,
        FallbackStrategy.crossScript,
        FallbackStrategy.downgradeQuality,
      ]);

      // 首行下移一格。
      await tester.tap(
        iconIn('smart-strategy-crossPlatform', AppIcons.chevronDown),
      );
      await tester.pump(const Duration(milliseconds: 220));
      expect(state.smartFailover.strategyOrder, <FallbackStrategy>[
        FallbackStrategy.crossScript,
        FallbackStrategy.crossPlatform,
        FallbackStrategy.downgradeQuality,
      ]);

      // 末行上移一格。
      await tester.tap(
        iconIn('smart-strategy-downgradeQuality', AppIcons.chevronUp),
      );
      await tester.pump(const Duration(milliseconds: 220));
      expect(state.smartFailover.strategyOrder, <FallbackStrategy>[
        FallbackStrategy.crossScript,
        FallbackStrategy.downgradeQuality,
        FallbackStrategy.crossPlatform,
      ]);

      // 落盘再读回来，顺序不能丢。
      final back = SmartFailoverConfig.decode(state.smartFailover.encode());
      expect(back.strategyOrder, state.smartFailover.strategyOrder);
    });

    testWidgets('边界行的 ↑ / ↓ 不越界', (tester) async {
      await pumpSheet(tester);
      final before = state.smartFailover.strategyOrder;

      await tester.tap(
        iconIn('smart-strategy-crossPlatform', AppIcons.chevronUp),
      );
      await tester.pump(const Duration(milliseconds: 160));
      await tester.tap(
        iconIn('smart-strategy-downgradeQuality', AppIcons.chevronDown),
      );
      await tester.pump(const Duration(milliseconds: 160));

      expect(state.smartFailover.strategyOrder, before);
    });

    testWidgets('跨平台顺序 ↑/↓ 换位，跳过项补全保持', (tester) async {
      await pumpSheet(tester);
      expect(
        state.smartFailover.platformOrder.take(3),
        <MusicPlatform>[
          MusicPlatform.qq,
          MusicPlatform.netease,
          MusicPlatform.kugou,
        ],
      );

      await tester.tap(iconIn('smart-platform-${MusicPlatform.kugou.id}', AppIcons.chevronUp));
      await tester.pump(const Duration(milliseconds: 220));
      expect(
        state.smartFailover.platformOrder.take(3),
        <MusicPlatform>[
          MusicPlatform.qq,
          MusicPlatform.kugou,
          MusicPlatform.netease,
        ],
      );

      await tester.tap(iconIn('smart-platform-${MusicPlatform.kugou.id}', AppIcons.chevronDown));
      await tester.pump(const Duration(milliseconds: 220));
      expect(
        state.smartFailover.platformOrder.take(3),
        <MusicPlatform>[
          MusicPlatform.qq,
          MusicPlatform.netease,
          MusicPlatform.kugou,
        ],
      );
      // 五个平台一个不丢。
      expect(state.smartFailover.platformOrder.length, 5);

      final back = SmartFailoverConfig.decode(state.smartFailover.encode());
      expect(back.platformOrder, state.smartFailover.platformOrder);
    });
  });

  group('跨脚本顺序：停用脚本不删平台指定', () {
    testWidgets('停用后绑定保留（标「已停用」），重新启用自动恢复', (tester) async {
      state.markSmartFailover(
        state.smartFailover.withPlatformScript(MusicPlatform.kuwo, 's2'),
      );
      await pumpSheet(tester);

      // 绑定生效：酷我那一行显示脚本 B。
      expect(
        find.descendant(
          of: rowKey('smart-binding-${MusicPlatform.kuwo.id}'),
          matching: find.text('脚本B'),
        ),
        findsOneWidget,
      );

      // 在「扩展音源切换顺序」里停用脚本 B。
      await tester.tap(
        find.descendant(
          of: rowKey('smart-script-s2'),
          matching: find.byType(IosSwitch),
        ),
      );
      await tester.pump(const Duration(milliseconds: 260));

      expect(
        state.lxScripts.firstWhere((s) => s.id == 's2').enabled,
        isFalse,
      );
      // 关键：绑定没被删，只是暂时失效。
      expect(
        state.smartFailover.platformScriptBindings[MusicPlatform.kuwo],
        's2',
      );
      expect(
        state.smartFailover.bindingUsesScript('s2'),
        isTrue,
      );
      expect(
        find.descendant(
          of: rowKey('smart-binding-${MusicPlatform.kuwo.id}'),
          matching: find.text('脚本B（已停用）'),
        ),
        findsOneWidget,
      );

      // 重新启用：绑定自动恢复成首选脚本。
      await tester.tap(
        find.descendant(
          of: rowKey('smart-script-s2'),
          matching: find.byType(IosSwitch),
        ),
      );
      await tester.pump(const Duration(milliseconds: 260));

      expect(state.lxScripts.firstWhere((s) => s.id == 's2').enabled, isTrue);
      final primary = state.smartFailover.primaryScriptFor(
        MusicPlatform.kuwo,
        <LxScriptRef>[
          for (final s in state.lxScripts)
            LxScriptRef(id: s.id, name: s.name, enabled: s.enabled),
        ],
      );
      expect(primary?.id, 's2');
    });

    testWidgets('脚本 ↑/↓ 改顺序；点平台行走选择器可改绑定', (tester) async {
      await pumpSheet(tester);

      // 脚本上移：s2 提到第一位。
      await tester.tap(iconIn('smart-script-s2', AppIcons.chevronUp));
      await tester.pump(const Duration(milliseconds: 220));
      expect(
        state.lxScripts.map((s) => s.id).toList(),
        <String>['s2', 's1', 's3'],
      );

      // 点「酷我」那一行走底部选择器，选脚本 C。
      await tester.tap(rowKey('smart-binding-${MusicPlatform.kuwo.id}'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('酷我音乐 · 指定音源'), findsOneWidget);
      await tester.tap(rowKey('smart-binding-script-s3'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        state.smartFailover.platformScriptBindings[MusicPlatform.kuwo],
        's3',
      );
      expect(
        find.descendant(
          of: rowKey('smart-binding-${MusicPlatform.kuwo.id}'),
          matching: find.text('脚本C'),
        ),
        findsOneWidget,
      );
    });
  });

  group('360dp 窄屏：零 RenderFlex 溢出', () {
    testWidgets('常规字号下滚完整张表都不报溢出', (tester) async {
      await pumpSheet(tester, size: const Size(360, 640));

      // 从上滚到底：每一屏都要能建起来且不抛 RenderFlex overflow。
      for (var i = 0; i < 10; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -260));
        await tester.pump(const Duration(milliseconds: 80));
        expect(
          tester.takeException(),
          isNull,
          reason: '360dp 窄屏滚动到第 $i 屏时出现布局报错',
        );
      }
      // 滚到底后还能看到最后一个分区。
      expect(find.text('扩展音源切换顺序'), findsOneWidget);
    });

    testWidgets('130% 系统字号同样不溢出', (tester) async {
      await pumpSheet(
        tester,
        size: const Size(360, 640),
        textScale: 1.3,
      );
      for (var i = 0; i < 10; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -260));
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('没有脚本时给出空态提示而不是空白', (tester) async {
      state.markLxScripts(const <LxScript>[]);
      await pumpSheet(tester, size: const Size(360, 640));
      for (var i = 0; i < 8; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -260));
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(find.textContaining('还没有添加扩展音源'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
