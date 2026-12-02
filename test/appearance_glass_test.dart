import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/liquid_glass.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/core/theme_preset.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/appearance.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    kGlassHiTrans = true;
  });

  // 全局量是材质层的每帧读口，测试之间必须复位，否则会串味。
  tearDown(() => kGlassHiTrans = true);

  // 外观页比 600dp 的测试视口长，卡片在折叠线以下：先把它滚到视口正中再点。
  //
  // `tester.ensureVisible` 会把目标行顶到视口最上沿，正好压在 62dp 折叠顶栏
  // 底下（顶栏是 Stack 里的一层遮罩，点击会落在它上面）。直接调
  // `Scrollable.ensureVisible` 并给 alignment: 0.5，行就停在中间，两头顶栏
  // 都不挡。
  Future<void> centerRow(WidgetTester tester, Finder row) async {
    await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
    await tester.pumpAndSettle();
  }

  Future<void> tapRow(WidgetTester tester, String label) async {
    final row = find.text(label);
    await centerRow(tester, row);
    await tester.tap(row);
    await tester.pumpAndSettle();
  }

  /// 「液态玻璃」现在同时出现在底栏材质三段控件与总开关行上，
  /// 所以按 Key 定位总开关那一行，而不是靠全页文字匹配。
  final Finder liquidRow = find.byKey(
    const ValueKey<String>('appearance-liquid-glass-row'),
  );

  Future<void> tapLiquidRow(WidgetTester tester) async {
    await centerRow(tester, liquidRow);
    await tester.tap(liquidRow);
    await tester.pumpAndSettle();
  }

  Future<void> pumpPage(
    WidgetTester tester,
    AppState state,
    SkinController skin,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AppearancePage(state: state, skin: skin),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('液态玻璃只剩一个总开关：写进 AppState，同时同步材质读口', (tester) async {
    final state = AppState();
    final skin = SkinController();
    await pumpPage(tester, state, skin);

    expect(liquidRow, findsOneWidget);
    expect(
      find.descendant(of: liquidRow, matching: find.text('液态玻璃')),
      findsOneWidget,
    );
    // 设置页那一行的重名开关已并进这里，不该再出现两个同义开关。
    expect(find.text('导航栏玻璃'), findsNothing);
    expect(find.text('折射与色散'), findsOneWidget);

    await tapLiquidRow(tester);
    expect(state.hiTransGlass, isFalse);
    expect(kGlassHiTrans, isFalse);

    await tapLiquidRow(tester);
    expect(state.hiTransGlass, isTrue);
    expect(kGlassHiTrans, isTrue);
  });

  testWidgets('总开关关掉时折射子项压暗且点不动', (tester) async {
    final state = AppState();
    final skin = SkinController();
    await pumpPage(tester, state, skin);
    expect(skin.glass, isTrue);

    await tapLiquidRow(tester);

    // 压暗用的就是外观页处理禁用色点那档透明度。
    expect(
      find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.38),
      findsWidgets,
    );

    // 没有玻璃面就没有折射可关：整行停掉点击，skin.glass 不该被翻。
    await tester.tap(find.text('折射与色散'), warnIfMissed: false);
    await tester.pump();
    expect(skin.glass, isTrue);
  });

  testWidgets('动态背景静止模式：写进 AppState（源码 MeshStaticModeKey）', (tester) async {
    final state = AppState();
    final skin = SkinController();
    await pumpPage(tester, state, skin);
    expect(state.meshStatic, isFalse);
    expect(find.text('动态背景静止模式'), findsOneWidget);

    await tapRow(tester, '动态背景静止模式');
    expect(state.meshStatic, isTrue);

    await tapRow(tester, '动态背景静止模式');
    expect(state.meshStatic, isFalse);
  });

  testWidgets('色板扩展：21 个强调色都在，且能选中新增的靛蓝', (tester) async {
    final state = AppState();
    // 动态主题关掉，色点才可点（跟源码同一条件）。
    final skin = SkinController(dynamicTheme: false);
    await pumpPage(tester, state, skin);

    expect(kAccentChoices.length, 21);
    for (final choice in kAccentChoices) {
      expect(find.bySemanticsLabel('强调色 ${choice.name}'), findsOneWidget);
    }

    await tester.tap(find.bySemanticsLabel('强调色 靛蓝'));
    await tester.pumpAndSettle();
    expect(skin.accent.toARGB32(), const Color(0xFF5E5CE6).toARGB32());
  });

  testWidgets('全局配色主题：选中海蓝后纸面带色相、强调色同步', (tester) async {
    final state = AppState();
    final skin = SkinController(dynamicTheme: false);
    await pumpPage(tester, state, skin);
    expect(skin.preset.id, 'ink');

    await tester.tap(find.bySemanticsLabel('配色主题 海蓝'));
    await tester.pumpAndSettle();

    expect(skin.preset.id, 'ocean');
    expect(MeiloSkin.activePreset.id, 'ocean');
    expect(skin.accent.toARGB32(), const Color(0xFF0A84FF).toARGB32());
    // 浅色纸面不再是中性 #F2F2F7 —— 已经带上了种子色的色相。
    expect(
      MeiloSkin.surfacesOf(skin.preset, false).page.toARGB32(),
      isNot(const Color(0xFFF2F2F7).toARGB32()),
    );

    // 清掉全局副作用，别让后续用例读到带色纸面。
    await skin.setThemePreset('ink');
    MeiloSkin.activePreset = kThemePresets.first;
  });

  test('皮肤：主题风格与播放页背景独立持久化', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final s = SkinController();
    await s.setThemeStyle(ThemeStyle.gradient);
    await s.setPlayerBackground(PlayerBackground.gradient);
    expect(MeiloSkin.activeStyle, ThemeStyle.gradient);

    final s2 = await SkinController.load();
    expect(s2.themeStyle, ThemeStyle.gradient);
    expect(s2.playerBackground, PlayerBackground.gradient);
    // 播放页设置不该反过来改变全局主题风格。
    expect(s2.preset.id, 'ink');

    MeiloSkin.activeStyle = ThemeStyle.solid;
    MeiloSkin.activePreset = kThemePresets.first;
  });
}
