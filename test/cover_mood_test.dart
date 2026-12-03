import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_color_utilities/material_color_utilities.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/core/theme_preset.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('封面取色风格：默认低调，可切鲜艳并持久化，reset 回低调', () async {
    final s = SkinController();
    expect(s.coverMood, CoverMood.calm);
    await s.setCoverMood(CoverMood.vivid);
    final again = await SkinController.load();
    expect(again.coverMood, CoverMood.vivid);
    await again.reset();
    expect(again.coverMood, CoverMood.calm);
  });

  test('鲜艳档抬高封面种子的面颜色彩度（低调夹 40、鲜艳夹 72）', () {
    final preset = coverPreset(const Color(0xFFFF375F));
    // 用深色档比较：浅色彩纸在 tone 96 附近被 sRGB 色域卡住，两档会顶到同一个
    // 最大彩度；深色档（tone 12.5）才看得出 8–40 与 12–72 的差别。
    MeiloSkin.vividCover = false;
    final calm = MeiloSkin.surfacesOf(preset, true).card;
    MeiloSkin.vividCover = true;
    final vivid = MeiloSkin.surfacesOf(preset, true).card;
    final cCalm = Hct.fromInt(calm.toARGB32()).chroma;
    final cVivid = Hct.fromInt(vivid.toARGB32()).chroma;
    expect(cVivid, greaterThan(cCalm));
    MeiloSkin.vividCover = false; // 还原静态开关，别串到别的用例
  });

  test('灰阶封面种子不会被鲜艳档染出彩度', () {
    final preset = coverPreset(const Color(0xFF808080));
    MeiloSkin.vividCover = true;
    final card = MeiloSkin.surfacesOf(preset, false).card;
    final chroma = Hct.fromInt(card.toARGB32()).chroma;
    expect(chroma, lessThan(6));
    MeiloSkin.vividCover = false;
  });

  test('浅色模式下鲜艳档画布彩度也明显高于低调档，且卡片更亮形成层次', () {
    final preset = coverPreset(const Color(0xFF0A84FF));
    MeiloSkin.vividCover = false;
    final calmSurfaces = MeiloSkin.surfacesOf(preset, false);
    MeiloSkin.vividCover = true;
    final vividSurfaces = MeiloSkin.surfacesOf(preset, false);
    final cCalm = Hct.fromInt(calmSurfaces.page.toARGB32()).chroma;
    final cVivid = Hct.fromInt(vividSurfaces.page.toARGB32()).chroma;
    expect(cVivid, greaterThan(cCalm));
    expect(
      Hct.fromInt(vividSurfaces.card.toARGB32()).tone,
      greaterThan(Hct.fromInt(vividSurfaces.page.toARGB32()).tone),
    );
    MeiloSkin.vividCover = false;
  });

  test('双色封面渐变产出 3 段过渡色，且 activeCoverSeed2 写入会触发 kCoverSeed2 通知', () {
    var notified = 0;
    void onSeed2() => notified++;
    kCoverSeed2.addListener(onSeed2);
    addTearDown(() {
      kCoverSeed2.removeListener(onSeed2);
      kCoverSeed2.value = null;
      MeiloSkin.activePreset = kThemePresets.first;
      MeiloSkin.activeStyle = ThemeStyle.solid;
      MeiloSkin.vividCover = false;
    });

    MeiloSkin.activeCoverSeed2 = const Color(0xFF0A84FF);
    expect(notified, 1);
    MeiloSkin.activeStyle = ThemeStyle.gradient;
    MeiloSkin.vividCover = true;
    MeiloSkin.activePreset = coverPreset(
      const Color(0xFFFF375F),
      seed2: MeiloSkin.activeCoverSeed2,
    );
    final grad = MeiloSkin.pageGradient(true);
    expect(grad.colors.length, 3);
    expect(grad.stops, const <double>[0.0, 0.48, 1.0]);
  });

  test('SkinController.accentFor 在动态主题 / 封面取色开启时跟随 kCoverSeed', () {
    addTearDown(() => kCoverSeed.value = null);
    final skin = SkinController(dynamicTheme: true);
    kCoverSeed.value = const Color(0xFF0A84FF);
    final dynamicAccent = skin.accentFor(false);
    expect(Hct.fromInt(dynamicAccent.toARGB32()).chroma, greaterThan(20));

    final fixedSkin = SkinController(dynamicTheme: false);
    expect(fixedSkin.accentFor(false), MeiloSkin.accentDefault);
  });
}
