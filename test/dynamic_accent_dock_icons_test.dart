import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/meilo_accent.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/meilo_dock.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_color_utilities/hct/hct.dart';

void main() {
  group('MeiloAccent.forGlass', () {
    const dull = Color(0xFF6B4A3F); // chroma ≈ 21，tone ≈ 39
    const saturated = Color(0xFFFF3B30); // chroma ≈ 77，tone ≈ 59
    const grey = Color(0xFF9E9E9E);
    const black = Color(0xFF000000);
    const white = Color(0xFFFFFFFF);

    (Color, Hct) result(Color seed, bool dark) {
      final color = MeiloAccent.forGlass(seed, isDark: dark);
      return (color, Hct.fromInt(color.toARGB32()));
    }

    test('深/浅两档都严格保留彩色种子的色相，并夹进干净彩度区间', () {
      for (final dark in <bool>[true, false]) {
        for (final seed in <Color>[dull, saturated]) {
          final source = Hct.fromInt(seed.toARGB32());
          final (color, hct) = result(seed, dark);
          expect(hct.hue, closeTo(source.hue, 0.5));
          expect(color.toARGB32(), isNot(seed.toARGB32()));
          if (dark) {
            expect(hct.chroma, greaterThanOrEqualTo(42.0 - 0.1));
            expect(hct.chroma, lessThanOrEqualTo(74.0 + 0.1));
            expect(hct.tone, greaterThanOrEqualTo(68.0 - 0.1));
            expect(hct.tone, lessThanOrEqualTo(82.0 + 0.1));
          } else {
            expect(hct.chroma, greaterThanOrEqualTo(46.0 - 0.1));
            expect(hct.chroma, lessThanOrEqualTo(70.0 + 0.1));
            expect(hct.tone, greaterThanOrEqualTo(38.0 - 0.1));
            expect(hct.tone, lessThanOrEqualTo(50.0 + 0.1));
          }
        }
      }
    });

    test('灰暗封面被抬进 jewel 档，荧光封面不会溢出 neon 上限', () {
      final (dullDark, dullHctDark) = result(dull, true);
      final (neonDark, neonHctDark) = result(saturated, true);
      expect(dullHctDark.tone, greaterThan(Hct.fromInt(dull.toARGB32()).tone));
      expect(dullHctDark.chroma, greaterThanOrEqualTo(42.0));
      expect(neonHctDark.chroma, lessThanOrEqualTo(74.0));
      expect(dullDark.toARGB32(), isNot(neonDark.toARGB32()));
    });

    test('achromatic 封面（灰/黑/白）回落到清晰高对比墨色', () {
      for (final seed in <Color>[grey, black, white]) {
        expect(MeiloAccent.isAchromatic(seed), isTrue);
        expect(MeiloAccent.forGlass(seed, isDark: true).toARGB32(), 0xFFFFFFFF);
        expect(
          MeiloAccent.forGlass(seed, isDark: false).toARGB32(),
          0xFF1C1C1E,
        );
      }
      for (final seed in <Color>[dull, saturated]) {
        expect(MeiloAccent.isAchromatic(seed), isFalse);
      }
    });
  });

  group('MeiloSkin.dockIndicatorTinted', () {
    test('封面色只染图标文字：选中块恒为纯净白药丸，不吃封面色', () {
      const accent = Color(0xFF0A84FF);
      for (final dark in <bool>[true, false]) {
        final neutral = MeiloSkin.dockIndicator(dark);
        expect(
          MeiloSkin.dockIndicatorTinted(accent, dark: dark).toARGB32(),
          neutral.toARGB32(),
        );
        // Issue #6：两档都是纯白 / 清透纯白，不再有 10% 灰。
        expect(neutral.r, greaterThanOrEqualTo(0.96));
        expect(neutral.g, greaterThanOrEqualTo(0.96));
        expect(neutral.b, greaterThanOrEqualTo(0.96));
      }
      expect(
        MeiloSkin.dockIndicatorTinted(const Color(0xFF9E9E9E), dark: true),
        MeiloSkin.dockIndicator(true),
      );
      expect(
        MeiloSkin.dockIndicatorTinted(const Color(0xFF9E9E9E), dark: false),
        MeiloSkin.dockIndicator(false),
      );
    });
  });

  group('AppIcons：SF/Cupertino 描边 → 实心配对', () {
    test('四个底栏导航与新增常量都在角色表中', () {
      expect(AppIcons.catalogue['navHomeFilled'], AppIcons.navHomeFilled);
      expect(
        AppIcons.catalogue['navDiscoverFilled'],
        AppIcons.navDiscoverFilled,
      );
      expect(AppIcons.catalogue['navLibraryFilled'], AppIcons.navLibraryFilled);
      expect(
        AppIcons.catalogue['navSettingsFilled'],
        AppIcons.navSettingsFilled,
      );
      expect(AppIcons.catalogue['volumeMid'], AppIcons.volumeMid);
    });

    test('结构字形仍互不相同，queue 与 listBulleted 不撞形', () {
      expect(AppIcons.structural.length, 10);
      expect(AppIcons.structural.toSet().length, 10);
      expect(AppIcons.queue, isNot(AppIcons.listBulleted));
    });

    test('搜索图标保持不动，配对字形都是真实 Cupertino 字形', () {
      expect(AppIcons.search, Icons.search_rounded);
      expect(AppIcons.navHome, CupertinoIcons.house);
      expect(AppIcons.navHomeFilled, CupertinoIcons.house_fill);
      expect(AppIcons.navDiscover, CupertinoIcons.compass);
      expect(AppIcons.navDiscoverFilled, CupertinoIcons.compass_fill);
      expect(AppIcons.navLibrary, CupertinoIcons.music_albums);
      expect(AppIcons.navLibraryFilled, CupertinoIcons.music_albums_fill);
      expect(AppIcons.navSettings, CupertinoIcons.gear_alt);
      expect(AppIcons.navSettingsFilled, CupertinoIcons.gear_alt_fill);
      expect(AppIcons.volumeMid, CupertinoIcons.speaker_2_fill);
    });
  });

  group('MeiloDock 动态封面色', () {
    const tabs = <MeiloDockTab>[
      MeiloDockTab(
        icon: AppIcons.navHome,
        activeIcon: AppIcons.navHomeFilled,
        label: '首页',
      ),
      MeiloDockTab(
        icon: AppIcons.navDiscover,
        activeIcon: AppIcons.navDiscoverFilled,
        label: '发现',
      ),
      MeiloDockTab(
        icon: AppIcons.navLibrary,
        activeIcon: AppIcons.navLibraryFilled,
        label: '书库',
      ),
      MeiloDockTab(
        icon: AppIcons.navSettings,
        activeIcon: AppIcons.navSettingsFilled,
        label: '设置',
      ),
    ];

    Widget host({
      required Color? accent,
      bool dark = false,
      bool reduceMotion = false,
      int index = 0,
    }) {
      return MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: MaterialApp(
          theme: ThemeData(
            brightness: dark ? Brightness.dark : Brightness.light,
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.blue,
              brightness: dark ? Brightness.dark : Brightness.light,
            ),
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                child: MeiloDock(
                  index: index,
                  dark: dark,
                  accent: accent,
                  tabs: tabs,
                  onSelected: (_) {},
                  onSearch: () {},
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('彩色封面：选中块保持中性，强调色只落在选中图标/文字', (tester) async {
      const cover = Color(0xFFFF3B30);
      final expected = MeiloAccent.forGlass(cover, isDark: false);
      await tester.pumpWidget(host(accent: cover));
      await tester.pumpAndSettle();

      final bar = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
      expect(
        bar.indicatorColor?.toARGB32(),
        MeiloSkin.dockIndicator(false).toARGB32(),
      );
      expect(bar.selectedIconColor?.toARGB32(), expected.toARGB32());
      // 问题 #1：选中块是中性透镜，不再有额外的封面色辉光。
      expect(bar.interactionGlowColor, isNull);
      expect(bar.tabs.first.glowColor, isNull);
      // 描边 → 实心：选中格用 activeIcon，未选中格仍用描边。
      expect(
        find.descendant(
          of: find.byType(GlassTabBar),
          matching: find.byIcon(AppIcons.navHomeFilled),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: find.byType(GlassTabBar),
          matching: find.byIcon(AppIcons.navHome),
        ),
        findsWidgets,
      );
    });

    testWidgets('换歌时平滑过渡，减弱动态效果时直接到终态且不抛异常', (tester) async {
      await tester.pumpWidget(host(accent: const Color(0xFF6B4A3F)));
      await tester.pumpAndSettle();
      await tester.pumpWidget(host(accent: const Color(0xFFFF3B30)));
      await tester.pump(const Duration(milliseconds: 160));
      // 320ms 的中途应该落在两个端点之间，而不是瞬间跳变。
      final mid = tester
          .widget<GlassTabBar>(find.byType(GlassTabBar))
          .selectedIconColor!;
      final start = MeiloAccent.forGlass(
        const Color(0xFF6B4A3F),
        isDark: false,
      );
      final end = MeiloAccent.forGlass(const Color(0xFFFF3B30), isDark: false);
      expect(mid.toARGB32(), isNot(start.toARGB32()));
      expect(mid.toARGB32(), isNot(end.toARGB32()));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<GlassTabBar>(find.byType(GlassTabBar))
            .selectedIconColor
            ?.toARGB32(),
        MeiloAccent.forGlass(const Color(0xFFFF3B30), isDark: false).toARGB32(),
      );

      await tester.pumpWidget(
        host(accent: const Color(0xFF0A84FF), reduceMotion: true),
      );
      await tester.pump();
      expect(
        tester
            .widget<GlassTabBar>(find.byType(GlassTabBar))
            .selectedIconColor
            ?.toARGB32(),
        MeiloAccent.forGlass(const Color(0xFF0A84FF), isDark: false).toARGB32(),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('深色模式半透胶囊上用浅色档动态色，深底取亮色不糊', (tester) async {
      const cover = Color(0xFF8A5A3B);
      // 2026-12-03：胶囊改成半透白（深色档 α0.22），压出来仍是深底，所以动态
      // 取色回到 isDark:true 的浅亮档；isDark:false 的 tone 38~50 深色压在
      // 深胶囊上会发闷发灰。
      final expected = MeiloAccent.forGlass(cover, isDark: true);
      await tester.pumpWidget(host(accent: cover, dark: true, index: 2));
      await tester.pumpAndSettle();

      final bar = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
      expect(bar.selectedIconColor?.toARGB32(), expected.toARGB32());
      // 浅色底档的深色不该再出现。
      expect(
        bar.selectedIconColor?.toARGB32(),
        isNot(MeiloAccent.forGlass(cover, isDark: false).toARGB32()),
      );
      // 深底上的动态色必须落在浅档（tone > 60），才有对比度。
      final hct = Hct.fromInt(expected.toARGB32());
      expect(hct.tone, greaterThan(60));
      expect(
        bar.indicatorColor?.toARGB32(),
        MeiloSkin.dockIndicator(true).toARGB32(),
      );
      expect(bar.interactionGlowColor, isNull);
      expect(bar.tabs.first.glowColor, isNull);
      expect(
        find.descendant(
          of: find.byType(GlassTabBar),
          matching: find.byIcon(AppIcons.navLibraryFilled),
        ),
        findsWidgets,
      );
    });
  });
}
