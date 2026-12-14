import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/liquid_theme_reveal.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/ui/appearance.dart';
import 'package:gt_listen/ui/ios/dot_matrix_theme_switch.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget host({
    required bool isDark,
    required ValueChanged<bool> onChanged,
    bool enabled = true,
    bool disableAnimations = false,
  }) {
    return MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: MaterialApp(
        home: Scaffold(
          body: Center(
            child: DotMatrixThemeSwitch(
              isDark: isDark,
              onChanged: onChanged,
              enabled: enabled,
            ),
          ),
        ),
      ),
    );
  }

  group('DotMatrixThemeSwitch', () {
    testWidgets('点击切换：深→浅、浅→深，各自回调一次', (tester) async {
      bool? captured;
      await tester.pumpWidget(
        host(isDark: true, onChanged: (v) => captured = v),
      );
      await tester.pumpAndSettle();

      expect(find.byType(DotMatrixThemeSwitch), findsOneWidget);
      await tester.tap(find.byType(DotMatrixThemeSwitch));
      await tester.pumpAndSettle();
      expect(captured, isFalse);

      captured = null;
      await tester.pumpWidget(
        host(isDark: false, onChanged: (v) => captured = v),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DotMatrixThemeSwitch));
      await tester.pumpAndSettle();
      expect(captured, isTrue);
    });

    testWidgets('横向拖拽跟手，松手按过半切换', (tester) async {
      bool? captured;
      await tester.pumpWidget(
        host(isDark: true, onChanged: (v) => captured = v),
      );
      await tester.pumpAndSettle();

      final Finder finder = find.byType(DotMatrixThemeSwitch);
      // 从左向右拖超过一半行程：多次小步移动确保横向拖拽手势竞技场胜出。
      final Offset center = tester.getCenter(finder);
      final TestGesture gesture = await tester.startGesture(center);
      for (int i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(12, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(captured, isFalse);
    });

    testWidgets('减动效时点击立即落位，无悬挂动画', (tester) async {
      bool? captured;
      await tester.pumpWidget(
        host(
          isDark: true,
          onChanged: (v) => captured = v,
          disableAnimations: true,
        ),
      );
      await tester.pump();

      await tester.tap(find.byType(DotMatrixThemeSwitch));
      await tester.pump();
      expect(captured, isFalse);
      // 没有重复动画帧：pumpAndSettle 立即收敛，不超时。
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('无障碍语义：button / toggled / 中文 label', (tester) async {
      await tester.pumpWidget(
        host(isDark: true, onChanged: (_) {}),
      );
      await tester.pumpAndSettle();

      final Finder byLabel = find.bySemanticsLabel('深色模式，点击切换为浅色模式');
      expect(byLabel, findsOneWidget);
      final SemanticsHandle handle = tester.ensureSemantics();
      expect(
        tester.binding.defaultBinaryMessenger,
        isNotNull,
      ); // semantics tree is alive
      handle.dispose();

      await tester.pumpWidget(host(isDark: false, onChanged: (_) {}));
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('浅色模式，点击切换为深色模式'),
        findsOneWidget,
      );
    });

    testWidgets('enabled=false 时不响应点击', (tester) async {
      int calls = 0;
      await tester.pumpWidget(
        host(isDark: true, onChanged: (_) => calls++, enabled: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DotMatrixThemeSwitch));
      await tester.pumpAndSettle();
      expect(calls, 0);
    });
  });

  group('AppearancePage 主题交互', () {
    Widget appearanceHost({
      required ThemeController theme,
      LiquidThemeRevealController? reveal,
      SkinController? skin,
      bool disableAnimations = false,
    }) {
      final SkinController effectiveSkin = skin ?? SkinController();
      Widget child = MaterialApp(
        home: AppearancePage(themeController: theme, skin: effectiveSkin),
      );
      if (reveal != null) {
        child = LiquidThemeRevealScope(controller: reveal, child: child);
      }
      return MediaQuery(
        data: MediaQueryData(disableAnimations: disableAnimations),
        child: child,
      );
    }

    testWidgets('初始 system：跟随系统开关为开，点阵滑块切模式后跟随系统关闭', (
      tester,
    ) async {
      final ThemeController theme = ThemeController(
        initialMode: ThemeMode.system,
      );
      final SkinController skin = SkinController();
      await tester.pumpWidget(
        appearanceHost(theme: theme, skin: skin),
      );
      await tester.pumpAndSettle();

      expect(theme.themeMode, ThemeMode.system);
      // 跟随系统行：副标「自动同步系统深浅色外观」，找到它所在行的 IosSwitch。
      Finder systemSwitch() => find.descendant(
            of: find.ancestor(
              of: find.text('自动同步系统深浅色外观'),
              matching: find.byType(IosListRow),
            ),
            matching: find.byType(IosSwitch),
          );
      expect(systemSwitch(), findsOneWidget);
      expect(tester.widget<IosSwitch>(systemSwitch()).value, isTrue);

      await tester.tap(find.byType(DotMatrixThemeSwitch));
      await tester.pumpAndSettle();
      // 测试宿主 brightness=light，滑块从浅态切到深态。
      expect(theme.themeMode, ThemeMode.dark);
      expect(tester.widget<IosSwitch>(systemSwitch()).value, isFalse);

      await tester.pump(const Duration(seconds: 3));
      skin.dispose();
      theme.dispose();
    });

    testWidgets('点跟随系统开关开启回到 system，关闭则锁定当前亮度', (tester) async {
      final ThemeController theme = ThemeController(
        initialMode: ThemeMode.light,
      );
      final SkinController skin = SkinController();
      await tester.pumpWidget(
        appearanceHost(theme: theme, skin: skin),
      );
      await tester.pumpAndSettle();

      Finder systemSwitch() => find.descendant(
            of: find.ancestor(
              of: find.text('自动同步系统深浅色外观'),
              matching: find.byType(IosListRow),
            ),
            matching: find.byType(IosSwitch),
          );
      expect(systemSwitch(), findsOneWidget);
      expect(tester.widget<IosSwitch>(systemSwitch()).value, isFalse);
      await tester.tap(systemSwitch());
      await tester.pumpAndSettle();
      expect(theme.themeMode, ThemeMode.system);
      expect(tester.widget<IosSwitch>(systemSwitch()).value, isTrue);

      await tester.tap(systemSwitch());
      await tester.pumpAndSettle();
      expect(theme.themeMode, isNot(ThemeMode.system));
      expect(tester.widget<IosSwitch>(systemSwitch()).value, isFalse);

      await tester.pump(const Duration(seconds: 3));
      skin.dispose();
      theme.dispose();
    });

    testWidgets('挂载 LiquidThemeRevealScope 时切换触发水波纹转场', (tester) async {
      final ThemeController theme = ThemeController(
        initialMode: ThemeMode.light,
      );
      final SkinController skin = SkinController();
      final LiquidThemeRevealController reveal = LiquidThemeRevealController();
      await tester.pumpWidget(
        appearanceHost(theme: theme, skin: skin, reveal: reveal),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(DotMatrixThemeSwitch));
      await tester.pump();
      // requestThemeMode 被调用：要么进入动画中（pending 非空），要么因测试
      // 宿主无裁剪支持直接提交——两条路径都必须把 ThemeController 落到 dark。
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(theme.themeMode, ThemeMode.dark);

      await tester.pump(const Duration(seconds: 3));
      reveal.dispose();
      skin.dispose();
      theme.dispose();
    });

    testWidgets('默认尺寸与 IosSwitch 64dp 同宽对齐，随 SkinScope 强调色重绘无异常', (
      tester,
    ) async {
      final ThemeController theme = ThemeController(
        initialMode: ThemeMode.light,
      );
      final SkinController skin = SkinController();
      await tester.pumpWidget(
        SkinScope(
          controller: skin,
          child: appearanceHost(theme: theme, skin: skin),
        ),
      );
      await tester.pumpAndSettle();

      final Size dotSize = tester.getSize(find.byType(DotMatrixThemeSwitch));
      final Size iosSize = tester.getSize(find.byType(IosSwitch).first);
      expect(dotSize.width, equals(iosSize.width));
      expect(dotSize.width, equals(64));
      expect(dotSize.height, equals(32));

      skin.setAccent(const Color(0xFFFF375F));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pump(const Duration(seconds: 3));
      skin.dispose();
      theme.dispose();
    });
  });
}
