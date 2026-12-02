/// 强调色校正 —— MeiloX `ColorExtractionUtils` 的 Flutter 移植。
///
/// 源码：`app/utils/color/ColorExtractionUtils.kt:24-32`（本地镜像
/// `D:/kaifa/apks/meilox_src/src/...`）。
///
/// **默认色改了（2026-11-03）**：上游 `MainActivity.kt:517-523` 的默认强调色是
/// 系统红（浅 `0xFFFF3B30` / 深 `0xFFFF4245`）。本项目把默认改成**主题墨色**
/// （浅纯黑 `0xFF000000` / 深纯白 `0xFFFFFFFF`）：开关轨道、进度条、选中标签
/// 这类「图标 + 文案」跟着正文墨色走，深浅主题各自自洽，不会一新增控件就冒红。
/// 想要红色仍可在「外观 → 强调色」里选「玫红」；红色此后只保留破坏性语义
/// （`MeiloSkin.destructive`，退出登录 / 删除）。上游那个 `Color.kt:16` 的
/// `0xFFEFB8C8` 依旧是零引用死常量，别拿它当默认。
///
/// 校正规则照旧，两条都不能省：
///
/// 1. 取封面色做强调色时必须做对比度校正：封面可能是一张亮黄图，直接把它的
///    主色铺到页面上，白字就没了。源码对 bg 与 bgEnd **两者**都要 ≥ 4.5:1。
/// 2. 灰阶种子（chroma < 4）压成中性色，免得调出一层脏色。
///
/// HCT 用 `material_color_utilities`（Flutter SDK 自带，见 pubspec）。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:material_color_utilities/hct/hct.dart';

class MeiloAccent {
  const MeiloAccent._();

  /// 浅色模式默认强调色 = 正文墨色（纯黑）。
  ///
  /// 上游是红 `0xFFFF3B30`，本项目改成墨色 —— 原因见文件头。
  static const Color lightSeed = Color(0xFF000000);

  /// 深色模式默认强调色 = 反相墨色（纯白，同上）。
  static const Color darkSeed = Color(0xFFFFFFFF);

  /// WCAG 黑白对比度相等的亮度点（`CoverBrightness.kt:9`）——
  /// 低于它的底色上应该放白字，高于它放黑字。
  static const double bodyLuminanceThreshold = 0.179128784747792;

  /// 强调色对背景的最低对比度（`ColorExtractionUtils.kt:18`）。
  static const double minContrast = 4.5;

  /// 取不到封面色时的 Palette 兜底（`ColorExtractionUtils.kt:163`）。
  static const Color paletteFallback = Color(0xFF1A237E);

  static Color defaultSeed(bool isDark) => isDark ? darkSeed : lightSeed;

  /// 强调色入口：**没有种子**（用户没选过色）时直接用源码里的静态主色，
  /// 不做校正 —— 因为 `MainActivity.kt:517-523` 就是把这个值原样塞进
  /// colorScheme.primary 的（红 0xFFFF3B30 对白底只有 3.54:1，若也送去校正，
  /// 全站默认红会被压暗成一坨，那不是 MeiloX 的样子）。只有「用户选了色」或
  /// 「取到了封面色」这两种情况才走 [forSeed] 的对比度修正。
  static Color resolve(Color? seed, {required bool isDark}) =>
      seed == null ? defaultSeed(isDark) : forSeed(seed, isDark: isDark);

  /// `themeAccentColor(seed, isDark)`：保留色相与彩度，只调 tone。
  static Color forSeed(Color seed, {required bool isDark}) {
    final Hct source = Hct.fromInt(seed.toARGB32());
    // 灰阶封面没有可取的颜色（chroma < 4），压成中性色，免得调出一层脏色。
    final double chroma = source.chroma < 4.0 ? 0.0 : source.chroma;
    final Color page = isDark
        ? const Color(0xFF000000)
        : const Color(0xFFFFFFFF);
    final Color pageEnd = isDark
        ? const Color(0xFF3A3A3C)
        : const Color(0xFFF2F2F7);

    double worst(Color c) =>
        math.min(_contrast(c, page), _contrast(c, pageEnd));

    // preserveSeed = true：种子本身够对比度就原样用，不做任何美化。
    if (worst(seed) >= minContrast) return seed;

    // 往哪个方向找：白字底（深色页面）要更亮的 tone，反之更暗。
    final bool lighter =
        _contrast(Colors.white, page) > _contrast(Colors.black, page);
    double lo = lighter ? source.tone : 0.0;
    double hi = lighter ? 100.0 : source.tone;
    Color? best;
    // 12 次二分：源码同一步数，100 的 tone 区间收敛到 0.024，肉眼无差。
    for (var i = 0; i < 12; i++) {
      final double mid = (lo + hi) / 2;
      final Color candidate = Color(Hct.from(source.hue, chroma, mid).toInt());
      if (worst(candidate) >= minContrast) {
        best = candidate;
        if (lighter) {
          hi = mid;
        } else {
          lo = mid;
        }
      } else if (lighter) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    // 极端底色（纯黑页面上要一张亮黄封面的强调色）可能无解，退纯白/纯黑。
    return best ?? (lighter ? Colors.white : Colors.black);
  }

  /// 液态玻璃上的封面色：严格保留色相，把彩度 / 亮度压进干净的高辨识区间。
  ///
  /// 灰度封面没有稳定色相，直接返回对应主题的高对比墨色，避免把玻璃染脏。
  /// 彩色封面则按深浅主题分别夹到 jewel-like 的 chroma/tone 区间：既救回
  /// 灰暗封面，也避免荧光封面在玻璃上溢出。
  static Color forGlass(Color seed, {required bool isDark}) {
    final Hct source = Hct.fromInt(seed.toARGB32());
    if (source.chroma < 6.0) {
      return isDark ? const Color(0xFFFFFFFF) : const Color(0xFF1C1C1E);
    }
    final double chroma;
    final double tone;
    if (isDark) {
      chroma = source.chroma.clamp(42.0, 74.0).toDouble();
      tone = source.tone.clamp(68.0, 82.0).toDouble();
    } else {
      chroma = source.chroma.clamp(46.0, 70.0).toDouble();
      tone = source.tone.clamp(38.0, 50.0).toDouble();
    }
    return Color(Hct.from(source.hue, chroma, tone).toInt());
  }

  /// 灰度（近无彩）封面判定：与 [forGlass] 使用同一条 chroma 阈值。
  static bool isAchromatic(Color color) =>
      Hct.fromInt(color.toARGB32()).chroma < 6.0;

  /// `accentContentColor`：压在强调色上的文字色。
  static Color content(Color accent) =>
      accent.computeLuminance() < bodyLuminanceThreshold
      ? Colors.white
      : Colors.black;

  /// `primaryContainer`：深色 accent@0.26、浅色 accent@0.16（`Theme.kt:31/86`）。
  static Color container(Color accent, {required bool isDark}) =>
      accent.withValues(alpha: isDark ? 0.26 : 0.16);

  /// `detailBackgroundColor`：详情页头图下面的整片底色。
  ///
  /// 源码走 HSL 16 次二分逼近 tone 22（深）/85（浅），再用 HCT 降饱和。
  /// 这里保留同一意图：色相不变，亮度按页面模式压到安全区，顶部降饱和到
  /// 上限（深 28 / 浅 30）。
  static Color detailBackground(Color seed, {required bool isDark}) {
    final Hct source = Hct.fromInt(seed.toARGB32());
    final double chroma = math.min(source.chroma, isDark ? 28.0 : 30.0);
    return Color(Hct.from(source.hue, chroma, isDark ? 22.0 : 85.0).toInt());
  }

  /// `detailBackgroundEndColor`：渐变末端 = 三通道线性 × 0.95。
  static Color detailBackgroundEnd(Color base) {
    final int argb = base.toARGB32();
    int scale(int channel) => (channel * 0.95).round().clamp(0, 255);
    return Color.fromARGB(
      0xFF,
      scale((argb >> 16) & 0xFF),
      scale((argb >> 8) & 0xFF),
      scale(argb & 0xFF),
    );
  }

  /// WCAG 对比度 (max+0.05)/(min+0.05)。
  static double _contrast(Color a, Color b) {
    final double la = a.computeLuminance();
    final double lb = b.computeLuminance();
    final double hi = math.max(la, lb);
    final double lo = math.min(la, lb);
    return (hi + 0.05) / (lo + 0.05);
  }
}
