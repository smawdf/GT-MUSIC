import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/core/meilo_type.dart';
import 'package:gt_listen/core/skin_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('默认值：动态主题开、强调色是皮肤默认色、字间距 0.7、悬浮底栏、玻璃开', () {
    final skin = SkinController();
    expect(skin.dynamicTheme, isTrue);
    expect(skin.accent.toARGB32(), MeiloSkin.accentDefault.toARGB32());
    // 字间距是**绝对值**：MeiloX PreferenceKeys.kt:55 默认 0.7f（sp），不是倍率。
    expect(skin.letterSpacing, MeiloType.defaultTracking);
    expect(skin.glass, isTrue);
  });

  test('load() 读回已落盘的设置项', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'skin.dynamic_theme': false,
      'skin.accent': const Color(0xFF30D158).toARGB32(),
      'skin.letter_spacing': 1.15,
      'skin.glass': false,
    });
    final skin = await SkinController.load();
    expect(skin.dynamicTheme, isFalse);
    expect(skin.accent.toARGB32(), const Color(0xFF30D158).toARGB32());
    expect(skin.letterSpacing, 1.15);
    expect(skin.glass, isFalse);
  });

  test('改一项会通知并落盘，再次 load 能读回来', () async {
    final skin = SkinController();
    var notified = 0;
    skin.addListener(() => notified += 1);

    await skin.setDynamicTheme(false);
    await skin.setAccent(const Color(0xFF0A84FF));
    await skin.setLetterSpacing(1.25);
    await skin.setGlass(false);
    expect(notified, 4);

    final again = await SkinController.load();
    expect(again.dynamicTheme, isFalse);
    expect(again.accent.toARGB32(), const Color(0xFF0A84FF).toARGB32());
    expect(again.letterSpacing, 1.25);
    expect(again.glass, isFalse);
  });

  test('设成同一个值不通知（滑杆每帧都会回调，不能每帧重建整树）', () async {
    final skin = SkinController(letterSpacing: 1.1);
    var notified = 0;
    skin.addListener(() => notified += 1);
    await skin.setLetterSpacing(1.1);
    await skin.setDynamicTheme(true);
    expect(notified, 0);
    await skin.setLetterSpacing(1.2);
    expect(notified, 1);
  });

  test('reset() 回到默认值，并把设置键清掉', () async {
    final skin = SkinController(
      dynamicTheme: false,
      accent: const Color(0xFF000000),
      letterSpacing: 0.9,
      glass: false,
    );
    await skin.reset();
    expect(skin.dynamicTheme, isTrue);
    expect(skin.accent.toARGB32(), MeiloSkin.accentDefault.toARGB32());
    expect(skin.letterSpacing, MeiloType.defaultTracking);
    expect(skin.glass, isTrue);

    final again = await SkinController.load();
    expect(again.dynamicTheme, isTrue);
    expect(again.letterSpacing, MeiloType.defaultTracking);
  });

  test('旧口径迁移：落盘的倍率 1.0 / 1.25 折成绝对值 0.7 / 0.875', () async {
    // 1.0/1.25 是「倍率时代」的值，都 > 上限 1.4 之外的判定不成立，
    // 所以迁移规则是：只把 > maxTracking 的值当倍率折算。
    SharedPreferences.setMockInitialValues(<String, Object>{
      'skin.letter_spacing': 1.6,
    });
    final skin = await SkinController.load();
    expect(skin.letterSpacing, closeTo(1.12, 1e-9)); // 1.6 × 0.7
  });

  test('字间距夹在 0–1.4：滑杆之外的脏值不许进 TextStyle', () async {
    final skin = SkinController();
    await skin.setLetterSpacing(9.0);
    expect(skin.letterSpacing, MeiloType.maxTracking);
    await skin.setLetterSpacing(-3.0);
    expect(skin.letterSpacing, 0.0);
  });

  test('皮肤几何不变量：封面比例能容下 44dp 圆键、底栏圆角撑满半高（正圆）', () {
    // 0.73 是量参照图得到的；再大一号就会把播放页标题挤成两行。
    expect(MeiloSkin.coverWidthRatio, greaterThan(0.65));
    expect(MeiloSkin.coverWidthRatio, lessThan(0.80));
    // 源码值：GlassBottomBar.kt:113 玻璃面 60dp。圆角自 2026-11-23 起是**正圆**
    // （YG：导航栏与播放条都改成正圆），用库的胶囊哨兵 9999 传给 shader —— 所以
    // 不变量从「两倍圆角小于面高」改成「圆角不小于半高」：小于半高就会露出直边。
    expect(MeiloSkin.dockHeight, 60);
    expect(MeiloSkin.radiusDock,
        greaterThanOrEqualTo(MeiloSkin.dockHeight / 2));
    // 44dp 的两颗圆键必须比 72dp 主键小，否则控制排重心会散。
    expect(MeiloSkin.glassButton, lessThan(MeiloSkin.playButton));
    // 一条 360dp 宽的屏上，封面留给标题行的余量（屏宽 - 封面）得够放两颗圆键。
    final room = 360 * (1 - MeiloSkin.coverWidthRatio);
    expect(room, greaterThan(MeiloSkin.glassButton));
  });

  test('底栏内容色取自 content，深色胶囊比浅色更实', () {
    // 未选中内容不压暗：源码 tint = if (selected) accent else colors.content，
    // content 即纯黑/纯白（GlassTokens.kt:120 / :150）。
    expect(MeiloSkin.text(true), const Color(0xFFFFFFFF));
    expect(MeiloSkin.text(false), const Color(0xFF000000));
    expect(MeiloSkin.dockAlpha(true), lessThan(MeiloSkin.dockAlpha(false)));
    expect(MeiloSkin.dockAlpha(true), greaterThan(0.5));
  });
}
