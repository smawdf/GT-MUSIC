import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gt_listen/core/meilo_accent.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/core/meilo_type.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/ios/swipe_track_row.dart';

/// Task 34（Batch C1）：Apple Music 视觉基础的守门测试。
///
/// 锁住四件事：品牌绯红令牌、等宽数字、封面按需发丝边、0.5dp 视网膜分隔线。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  bool hasTabular(TextStyle style) =>
      style.fontFeatures?.any((f) => f.feature == FontFeature.tabularFigures().feature) ??
      false;

  Widget host({
    required Widget child,
    bool dark = false,
    SkinController? skin,
  }) {
    final app = MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: const Size(390, 844)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: child,
        ),
      ),
      theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
    );
    if (skin == null) return app;
    return SkinScope(controller: skin, child: app);
  }

  group('Apple Music 品牌色令牌', () {
    test('浅深两档绯红常量', () {
      expect(MeiloSkin.appleMusicRed(false).toARGB32(), 0xFFFA243C);
      expect(MeiloSkin.appleMusicRed(true).toARGB32(), 0xFFFA2D48);
    });

    testWidgets('musicBrandAccent：默认墨色 → 绯红；自定义彩色 → 校正后的蓝', (
      tester,
    ) async {
      // 没有 SkinScope / 默认种子是黑白时都返回绯红。
      await tester.pumpWidget(host(child: const SizedBox.shrink()));
      final context = tester.element(find.byType(SizedBox));
      expect(
        MeiloSkin.musicBrandAccent(context).toARGB32(),
        MeiloSkin.appleMusicRedLight.toARGB32(),
      );
      expect(
        MeiloSkin.musicBrandAccent(
          context,
          override: const Color(0xFF000000),
        ).toARGB32(),
        MeiloSkin.appleMusicRedLight.toARGB32(),
      );
      expect(
        MeiloSkin.musicBrandAccent(
          context,
          override: const Color(0xFFFFFFFF),
        ).toARGB32(),
        MeiloSkin.appleMusicRedLight.toARGB32(),
      );

      // 彩色种子走 MeiloAccent.resolve 的对比度校正。
      const blue = Color(0xFF0A84FF);
      final corrected = MeiloAccent.resolve(blue, isDark: false);
      expect(
        MeiloSkin.musicBrandAccent(context, override: blue).toARGB32(),
        corrected.toARGB32(),
      );
      // 蓝色种子经过对比度校正 —— 断言它确实来自 MeiloAccent.resolve，
      // 而不是「原样透传」或「退回绯红」。
      expect(corrected.toARGB32(), isNot(blue.toARGB32()));
      expect(corrected.toARGB32(), isNot(MeiloSkin.appleMusicRedLight.toARGB32()));

      // SkinController 带着自定义色（用户选过色）时，override 传它的 accent
      // 即跟随用户选色。
      final skin = SkinController(accent: blue);
      expect(skin.accent.toARGB32(), blue.toARGB32());
      await tester.pumpWidget(host(child: const SizedBox.shrink(), skin: skin));
      final scoped = tester.element(find.byType(SizedBox));
      expect(SkinScope.maybeOf(scoped)?.accent.toARGB32(), blue.toARGB32());
      expect(
        MeiloSkin.musicBrandAccent(
          scoped,
          override: SkinScope.maybeOf(scoped)?.accent,
        ).toARGB32(),
        corrected.toARGB32(),
      );
    });

    testWidgets('AppleSwipeTrackRow 收藏底色为绯红，非纯黑', (tester) async {
      // 用 pointer 拖到阈值之间并保持住，读取面板 ColoredBox 的颜色。
      final key = const ValueKey<String>('fav-panel-row');
      await tester.pumpWidget(
        host(
          dark: true,
          child: SizedBox(
            height: 64,
            child: AppleSwipeTrackRow(
              key: key,
              onToggleFavorite: () {},
              isFavorite: false,
              child: const Text('收藏行'),
            ),
          ),
        ),
      );
      final center = tester.getCenter(find.text('收藏行'));
      final gesture = await tester.startGesture(center);
      await gesture.moveTo(center - const Offset(80, 0));
      await tester.pump();

      final boxes = find.descendant(
        of: find.byKey(key),
        matching: find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color != Colors.transparent,
        ),
      );
      expect(boxes, findsWidgets);
      final colors = boxes
          .evaluate()
          .map((e) => (e.widget as ColoredBox).color.toARGB32())
          .toList();
      expect(colors, contains(MeiloSkin.appleMusicRedDark.toARGB32()));
      expect(colors, isNot(contains(0xFF000000)));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));
    });
  });

  group('等宽数字', () {
    test('MeiloType.style / withTabular 注入 tabularFigures', () {
      expect(hasTabular(MeiloType.style()), isFalse);
      expect(hasTabular(MeiloType.style(tabular: true)), isTrue);
      expect(
        hasTabular(MeiloType.withTabular(MeiloType.footnote(0.7))),
        isTrue,
      );
      // withTabular 不丢原来的 feature。
      final base = MeiloType.style().copyWith(
        fontFeatures: const <FontFeature>[FontFeature.enable('ss01')],
      );
      final merged = MeiloType.withTabular(base);
      expect(hasTabular(merged), isTrue);
      expect(merged.fontFeatures!.map((f) => f.feature), contains('ss01'));
    });
  });

  group('CoverArt 发丝边框', () {
    Widget card({required bool showBorder}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: const Size(390, 844)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: CoverArt(
            url: '',
            size: 64,
            showBorder: showBorder,
          ),
        ),
      ),
    );

    testWidgets('默认不渲染 Border 描边层', (tester) async {
      await tester.pumpWidget(card(showBorder: false));
      final borders = find.descendant(
        of: find.byType(CoverArt),
        matching: find.byWidgetPredicate((w) {
          if (w is! DecoratedBox || w.decoration is! BoxDecoration) return false;
          return (w.decoration as BoxDecoration).border != null;
        }),
      );
      expect(borders, findsNothing);
    });

    testWidgets('showBorder: true 渲染 0.5dp 发丝边', (tester) async {
      await tester.pumpWidget(card(showBorder: true));
      final borders = find.descendant(
        of: find.byType(CoverArt),
        matching: find.byWidgetPredicate((w) {
          if (w is! DecoratedBox || w.decoration is! BoxDecoration) return false;
          return (w.decoration as BoxDecoration).border != null;
        }),
      );
      expect(borders, findsOneWidget);
      final decoration =
          (borders.evaluate().single.widget as DecoratedBox).decoration
              as BoxDecoration;
      final border = decoration.border! as Border;
      expect(border.top.width, IosKit.hairline);
      expect(border.top.color.a, closeTo(0.08, 0.01));
    });
  });

  test('IosKit.hairline 是 0.5dp', () {
    expect(IosKit.hairline, 0.5);
  });
}
