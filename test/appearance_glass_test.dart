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
    kGlassRefraction = kDefaultGlassRefraction;
    kGlassTransparency = kDefaultGlassTransparency;
  });

  // 全局量是材质层的每帧读口，测试之间必须复位，否则会串味。
  tearDown(() {
    kGlassHiTrans = true;
    kGlassRefraction = kDefaultGlassRefraction;
    kGlassTransparency = kDefaultGlassTransparency;
  });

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

  /// 「播放页进度条高透玻璃」是外观页的总开关行，按 Key 定位而非全页文字匹配。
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

  testWidgets('播放页进度条高透玻璃是唯一总开关：写进 AppState，同时同步材质读口', (tester) async {
    final state = AppState();
    final skin = SkinController();
    await pumpPage(tester, state, skin);

    expect(liquidRow, findsOneWidget);
    expect(
      find.descendant(of: liquidRow, matching: find.text('播放页进度条高透玻璃')),
      findsOneWidget,
    );
    // 设置页那一行的重名开关已并进这里，不该再出现两个同义开关。
    expect(find.text('导航栏玻璃'), findsNothing);
    // 「折射与色散」布尔子开关已移除：折射是上面那块连续滑块。
    expect(find.text('折射与色散'), findsNothing);
    // 三档材质分段整块移除（「纯色」两个字仍出现在主题风格菜单里，
    // 所以按旧分段的 Key 与标题判断，而不是全页文字匹配）。
    expect(
      find.byKey(const ValueKey<String>('appearance-bar-material')),
      findsNothing,
    );
    expect(find.text('底栏与播放条材质'), findsNothing);

    await tapLiquidRow(tester);
    expect(state.hiTransGlass, isFalse);
    expect(kGlassHiTrans, isFalse);

    await tapLiquidRow(tester);
    expect(state.hiTransGlass, isTrue);
    expect(kGlassHiTrans, isTrue);
  });

  testWidgets('两个玻璃滑块：0%–100% 连续可调，实时写进皮肤与全局读口', (tester) async {
    final state = AppState();
    final skin = SkinController();
    await pumpPage(tester, state, skin);

    final refractionRow = find.byKey(
      const ValueKey<String>('appearance-glass-refraction'),
    );
    final transparencyRow = find.byKey(
      const ValueKey<String>('appearance-glass-transparency'),
    );
    expect(refractionRow, findsOneWidget);
    expect(transparencyRow, findsOneWidget);

    // 默认 60% / 40%。
    expect(
      find.descendant(of: refractionRow, matching: find.text('60%')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: transparencyRow, matching: find.text('40%')),
      findsOneWidget,
    );

    // 拖到两端都是合法值（0 与 1），并同步全局读口。
    final refSlider = tester.widget<IosSlider>(
      find.descendant(of: refractionRow, matching: find.byType(IosSlider)),
    );
    refSlider.onChanged(0.0);
    await tester.pumpAndSettle();
    expect(skin.glassRefraction, 0.0);
    expect(kGlassRefraction, 0.0);
    expect(
      find.descendant(of: refractionRow, matching: find.text('0%')),
      findsOneWidget,
    );

    final transSlider = tester.widget<IosSlider>(
      find.descendant(of: transparencyRow, matching: find.byType(IosSlider)),
    );
    transSlider.onChanged(1.0);
    await tester.pumpAndSettle();
    expect(skin.glassTransparency, 1.0);
    expect(kGlassTransparency, 1.0);
    expect(
      find.descendant(of: transparencyRow, matching: find.text('100%')),
      findsOneWidget,
    );
  });

  testWidgets('总开关关掉后底栏参数仍可调（磨砂纯色已取消，没有死行）', (tester) async {
    final state = AppState();
    final skin = SkinController();
    await pumpPage(tester, state, skin);

    await tapLiquidRow(tester);
    expect(state.hiTransGlass, isFalse);

    // 两个滑块不在总开关的禁用子树里：底栏永远走液态玻璃，参数始终有意义。
    final refractionRow = find.byKey(
      const ValueKey<String>('appearance-glass-refraction'),
    );
    final slider = tester.widget<IosSlider>(
      find.descendant(of: refractionRow, matching: find.byType(IosSlider)),
    );
    slider.onChanged(0.35);
    await tester.pumpAndSettle();
    expect(skin.glassRefraction, 0.35);
  });

  testWidgets('静态背景（省电）：写进 AppState（源码 MeshStaticModeKey）', (tester) async {
    final state = AppState();
    final skin = SkinController();
    await pumpPage(tester, state, skin);
    expect(state.meshStatic, isFalse);
    // 静态背景行位于「播放页视觉」段，按 Key 定位。
    final meshRow = find.byKey(const ValueKey<String>('appearance-mesh-static'));
    expect(meshRow, findsOneWidget);
    expect(
      find.descendant(of: meshRow, matching: find.text('静态背景（省电）')),
      findsOneWidget,
    );

    await centerRow(tester, meshRow);
    await tester.tap(meshRow);
    await tester.pumpAndSettle();
    expect(state.meshStatic, isTrue);

    await centerRow(tester, meshRow);
    await tester.tap(meshRow);
    await tester.pumpAndSettle();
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

    final accent = find.bySemanticsLabel('强调色 靛蓝');
    // 色点在 800x600 视口底部：先 ensureVisible + pumpAndSettle，再 centerRow
    // 把它挪到视口正中（顶栏遮罩会吃掉贴边的点击）。
    await tester.ensureVisible(accent);
    await tester.pumpAndSettle();
    await centerRow(tester, accent);
    await tester.tap(accent);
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
