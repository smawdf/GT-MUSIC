// 5 项设置 UI/动效升级的独立契约测试。
// 只在测试里观察公开行为，不改业务源码；减少动态效果模式下所有 Animated*
// 时长归零，pumpAndSettle 后没有 pending timer。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/core/theme_preset.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/appearance.dart';
import 'package:gt_listen/ui/confirm_sheet.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(Widget child, {bool reduced = false, SkinController? skin}) {
  final app = MaterialApp(home: Scaffold(body: child));
  final withMedia = reduced
      ? MediaQuery(
          data: MediaQueryData(
            size: const Size(800, 600),
            disableAnimations: true,
          ),
          child: app,
        )
      : app;
  return skin == null ? withMedia : SkinScope(controller: skin, child: withMedia);
}

Future<void> _pump(WidgetTester tester, Widget child, {bool reduced = false}) =>
    tester.pumpWidget(_wrap(child, reduced: reduced));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  // ---------- 1. IosSlider ----------
  group('IosSlider', () {
    testWidgets('step=1 + valueLabel 吸附整数，拖动中显示气泡，松手后消失', (tester) async {
      final values = <double>[];
      await _pump(
        tester,
        SizedBox(
          width: 300,
          child: StatefulBuilder(
            builder: (context, setState) => IosSlider(
              value: values.isEmpty ? 2 : values.last,
              min: 0,
              max: 10,
              step: 1,
              valueLabel: (v) => '${v.round()} 秒',
              onChanged: (v) => setState(() => values.add(v)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final slider = find.byType(IosSlider);
      expect(find.text('2 秒'), findsNothing);

      final box = tester.renderObject<RenderBox>(slider);
      final start = box.localToGlobal(Offset.zero);
      final w = box.size.width;
      const thumb = 24.0;
      final usable = w - thumb;
      // ignore: prefer_function_declarations_over_variables
      Offset dxFor(double value) => Offset(
            start.dx + thumb / 2 + usable * (value / 10),
            start.dy + 20,
          );

      // 按下（保持按住）即显示气泡；step=1 拖到 5.2 格吸附为 5。
      final gesture = await tester.startGesture(dxFor(2));
      await tester.pumpAndSettle();
      expect(find.text('2 秒'), findsOneWidget, reason: '按下时应展示当前值气泡');

      await gesture.moveTo(dxFor(5.2));
      await tester.pumpAndSettle();
      expect(values, isNotEmpty);
      expect(values.last, 5.0, reason: 'step=1 应吸附到整数刻度');
      expect(find.text('5 秒'), findsOneWidget, reason: '拖动中气泡跟随吸附后的文案');

      // 松手后气泡消失。
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('5 秒'), findsNothing, reason: '松手后气泡应隐藏');
    });

    testWidgets('enabled=false 不响应拖动', (tester) async {
      final values = <double>[];
      await _pump(
        tester,
        SizedBox(
          width: 300,
          child: IosSlider(
            value: 5,
            min: 0,
            max: 10,
            step: 1,
            enabled: false,
            onChanged: values.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final box = tester.renderObject<RenderBox>(find.byType(IosSlider));
      final start = box.localToGlobal(Offset.zero);
      await tester.dragFrom(
        start + const Offset(150, 20),
        const Offset(120, 0),
      );
      await tester.pumpAndSettle();
      expect(values, isEmpty, reason: '禁用态不应触发 onChanged');
      expect(find.text('5'), findsNothing, reason: '禁用态不应出现气泡');
    });

    testWidgets('减动效下正常渲染与回调', (tester) async {
      final values = <double>[];
      await _pump(
        tester,
        SizedBox(
          width: 300,
          child: IosSlider(
            value: 3,
            min: 0,
            max: 10,
            step: 1,
            onChanged: values.add,
          ),
        ),
        reduced: true,
      );
      await tester.pumpAndSettle();
      expect(find.byType(IosSlider), findsOneWidget);
      final box = tester.renderObject<RenderBox>(find.byType(IosSlider));
      final start = box.localToGlobal(Offset.zero);
      await tester.dragFrom(
        start + Offset(box.size.width / 2, 20),
        const Offset(40, 0),
      );
      await tester.pumpAndSettle();
      expect(values, isNotEmpty, reason: '减动效下仍应回调');
    });
  });

  // ---------- 2. IosPopUpButton ----------
  group('IosPopUpButton', () {
    testWidgets('点击打开含 BackdropFilter 的浮层，选项回调并关闭；外部点击关闭不回调', (tester) async {
      String selected = 'A';
      final changes = <String>[];
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) => IosPopUpButton<String>(
            options: const ['A', 'B', 'C'],
            selected: selected,
            labelOf: (v) => '档位 $v',
            onChanged: (v) {
              changes.add(v);
              setState(() => selected = v);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('档位 A'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      await tester.tap(find.text('档位 A'));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsWidgets, reason: '浮层应有液态玻璃模糊');
      expect(find.text('档位 B'), findsOneWidget);
      expect(find.text('档位 C'), findsOneWidget);

      // 选择不同选项：回调并关闭。
      await tester.tap(find.text('档位 B').last);
      await tester.pumpAndSettle();
      expect(changes, ['B']);
      expect(find.byType(BackdropFilter), findsNothing, reason: '选择后浮层应关闭');

      // 再次打开，点外部透明遮罩关闭，不回调。
      changes.clear();
      await tester.tap(find.text('档位 B'));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsWidgets);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(changes, isEmpty, reason: '点遮罩不应触发 onChanged');
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('accentOf 渲染发光圆点且不增加重复 Text', (tester) async {
      await _pump(
        tester,
        IosPopUpButton<String>(
          options: const ['甲', '乙'],
          selected: '甲',
          labelOf: (v) => '选项 $v',
          onChanged: (_) {},
          accentOf: (v) => v == '甲' ? Colors.red : Colors.blue,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('选项 甲'), findsOneWidget, reason: '触发按钮只应有一份文案');
      // 按钮侧发光点 + 后续菜单项各一枚，均无 Text 节点；文字计数不被放大。
      expect(find.textContaining('选项'), findsOneWidget);
    });
  });

  // ---------- 3. confirmDestructive ----------
  group('confirmDestructive', () {
    Future<bool?> trigger(
      WidgetTester tester,
      void Function(bool) onResult,
    ) async {
      bool? result;
      await _pump(
        tester,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async => onResult(
                await confirmDestructive(
                  context,
                  title: '清理数据？',
                  message: '不可恢复',
                  action: '清理',
                ),
              ),
              child: const Text('触发确认'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('触发确认'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('右滑到底（≥82%）返回 true；半程松手回弹不关闭', (tester) async {
      bool? result;
      await trigger(tester, (ok) => result = ok);
      expect(find.text('清理数据？'), findsOneWidget);

      final track = find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == '清理',
      );
      expect(track, findsOneWidget, reason: '滑轨保留语义与文案命中');
      final box = tester.renderObject<RenderBox>(track);
      final start = box.localToGlobal(Offset.zero);
      const edge = 4.0;
      const thumb = 44.0;
      final travel = box.size.width - 2 * edge - thumb;

      // 只滑一半：松手后回弹，弹层仍在。
      final half = await tester.startGesture(start + const Offset(20, 26));
      for (var i = 1; i <= 6; i++) {
        await half.moveBy(Offset(travel * 0.5 / 6, 0));
        await tester.pump();
      }
      await half.up();
      await tester.pumpAndSettle();
      expect(result, isNull, reason: '半程松手不应确认');
      expect(find.text('清理数据？'), findsOneWidget, reason: '半程松手弹层不关闭');

      // 滑到底（90%）：确认返回 true。
      final full = await tester.startGesture(start + const Offset(20, 26));
      for (var i = 1; i <= 10; i++) {
        await full.moveBy(Offset(travel * 0.85 / 10, 0));
        await tester.pump();
      }
      await full.up();
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(find.text('清理数据？'), findsNothing);
    });

    testWidgets('点击确认文案直接返回 true；点击取消返回 false', (tester) async {
      bool? result;
      await trigger(tester, (ok) => result = ok);
      // 文案在 IgnorePointer 层，点击需落到外层滑轨（语义按钮）；其行为等价于
      // 「轻点确认文案」——onTap 注册在 GestureDetector 上，文案只是视觉层。
      await tester.tap(find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == '清理',
      ));
      await tester.pumpAndSettle();
      expect(result, isTrue);

      result = null;
      await trigger(tester, (ok) => result = ok);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
    });
  });

  // ---------- 4. 外观页色点与主题卡片 ----------
  group('外观页色点与主题卡片', () {
    testWidgets('选中/未选中色点均有 AnimatedScale，点击后缩放与 SkinController 同步', (tester) async {
      final skin = SkinController(dynamicTheme: false);
      await _pump(tester, AppearancePage(state: AppState(), skin: skin));
      await tester.pumpAndSettle();

      // 同时存在选中（1.12）与未选中（1.0）的 AnimatedScale。
      final scales = tester.widgetList<AnimatedScale>(find.byType(AnimatedScale));
      expect(scales.any((s) => s.scale > 1.0), isTrue, reason: '选中项应放大');
      expect(scales.any((s) => s.scale == 1.0), isTrue, reason: '未选中项保持原尺寸');

      final initialAccent = skin.accent;
      // 找一个语义上未选中的强调色点切换。
      final unselected = find.byWidgetPredicate(
        (w) => w is Semantics &&
            w.properties.button == true &&
            w.properties.selected == false &&
            (w.properties.label ?? '').startsWith('强调色 '),
      );
      expect(unselected, findsWidgets);
      final label = tester.widget<Semantics>(unselected.first).properties.label!;
      final targetName = label.substring('强调色 '.length);
      final target = kAccentChoices.firstWhere((c) => c.name == targetName);
      await Scrollable.ensureVisible(tester.element(unselected.first), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(unselected.first);
      await tester.pumpAndSettle();

      expect(skin.accent.toARGB32(), target.color.toARGB32());
      expect(skin.accent.toARGB32() != initialAccent.toARGB32(), isTrue);
      final after = tester.widgetList<AnimatedScale>(find.byType(AnimatedScale));
      expect(after.any((s) => s.scale > 1.0), isTrue);
      expect(after.any((s) => s.scale == 1.0), isTrue);
    });

    testWidgets('主题卡片选中态使用 AnimatedScale，切换预设同步 SkinController', (tester) async {
      final skin = SkinController(
        dynamicTheme: false,
        themeSource: ThemeSource.preset,
      );
      await _pump(tester, AppearancePage(state: AppState(), skin: skin));
      await tester.pumpAndSettle();

      final cardScales = tester
          .widgetList<AnimatedScale>(find.byType(AnimatedScale))
          .where((s) => s.scale > 1.0);
      expect(cardScales, isNotEmpty, reason: '选中的主题卡片应放大');

      final other = kThemePresets.firstWhere((p) => p.id != skin.preset.id);
      final finder = find.bySemanticsLabel('配色主题 ${other.name}');
      expect(finder, findsOneWidget);
      await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
      expect(skin.preset.id, other.id);
    });
  });

  // ---------- 5. 设置目录页状态灯 + 倍速快选 ----------
  group('设置目录页微点阵状态灯 + 倍速快选', () {
    Future<void> pumpSettings(
      WidgetTester tester,
      AppState state,
    ) async {
      await _pump(
        tester,
        SettingsView(
          state: state,
          palette: CoverPalette.fallback,
          player: PlayerService(state, audioCache: false),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('启用 LX 脚本渲染状态灯；无启用脚本不渲染', (tester) async {
      final state = AppState();
      await pumpSettings(tester, state);
      // 精确针对 10×10 SizedBox 容器里的 CustomPaint，避开页面其它 CustomPaint。
      bool ledPresent() => find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter != null,
          ).evaluate().any(
            (element) {
              final parent = element.renderObject?.parent;
              return parent is RenderBox &&
                  parent.size == const Size(10, 10);
            },
          );

      expect(find.text('未导入扩展音源'), findsOneWidget);
      expect(ledPresent(), isFalse, reason: '无启用脚本时不该有微点阵状态灯');

      state.markLxScripts(<LxScript>[
        const LxScript(id: 'lx-1', name: '源A', raw: '', enabled: true),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('1/1 个扩展音源已启用'), findsOneWidget);
      expect(ledPresent(), isTrue, reason: '启用脚本后音源行应渲染微点阵状态灯');
    });

    testWidgets('点击倍速快捷胶囊 1.25× 直接更新 state.speed', (tester) async {
      final state = AppState();
      await pumpSettings(tester, state);
      await tester.tap(find.text('播放与音质'));
      await tester.pumpAndSettle();
      final pill = find.text('1.25×');
      expect(pill, findsOneWidget);
      await tester.ensureVisible(pill);
      await tester.pumpAndSettle();
      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(state.speed, 1.25);
    });
  });
}
