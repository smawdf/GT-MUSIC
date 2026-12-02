/// 字体与字号 —— 逐行照抄 MeiloX 的 `ui/theme/Type.kt`。
///
/// 原文（Kotlin）：
/// ```
/// val AppFontFamily = FontFamily(Font(R.font.sf_pro, FontWeight.Normal))
/// fun appTypography(letterSpacing: TextUnit): Typography {
///   val base = TextStyle(fontFamily = AppFontFamily, letterSpacing = letterSpacing)
///   headlineLarge  = Bold      34.sp / 41.sp
///   headlineMedium = Bold      28.sp / 34.sp
///   headlineSmall  = Bold      22.sp / 28.sp
///   titleLarge     = SemiBold  20.sp / 25.sp
///   titleMedium    = SemiBold  17.sp / 22.sp
///   titleSmall     = SemiBold  15.sp / 20.sp
///   bodyLarge      = Normal    17.sp / 22.sp
///   bodyMedium     = Normal    15.sp / 20.sp
///   bodySmall      = Normal    13.sp / 18.sp
///   labelLarge     = SemiBold  17.sp / 22.sp
///   labelMedium    = Medium    12.sp / 16.sp
///   labelSmall     = Medium    10.sp / 12.sp
/// }
/// ```
/// sp 与 Flutter 的 fontSize 是同一个单位（逻辑像素），不需要乘 density。
///
/// 字间距：MeiloX 的 `InterfaceLetterSpacingKey` 默认 `0.7f`、上限 `1.4f`
/// （`constants/PreferenceKeys.kt:55-57`），是**绝对值**（sp），不是倍率 ——
/// 所以这里也用绝对值，老代码里「倍率 1.0 = 无间距」的口径一律按
/// `letterSpacing = (倍率 - 1) * kTrackingPerUnit` 换算，别再把倍率当间距用。
library;

import 'package:flutter/material.dart';

class MeiloType {
  const MeiloType._();

  /// 与 pubspec 里 `fonts:` 声明的 family 逐字一致。
  static const String family = 'SF Pro';

  /// 默认字间距（`DefaultInterfaceLetterSpacing = 0.7f`）。
  static const double defaultTracking = 0.7;

  /// 滑杆上限（`MaxInterfaceLetterSpacing = 1.4f`）。
  static const double maxTracking = 1.4;

  /// 旧皮肤开关里 letterSpacing 是倍率（1.0 = 不调）。1.15 倍 ≈ 0.7sp。
  static double trackingFromRatio(double ratio) => ratio * defaultTracking;

  /// 单条样式。跑正文时用它，别直接写 TextStyle(fontSize:)。
  static TextStyle style({
    double size = 15,
    FontWeight weight = FontWeight.w400,
    double? lineHeight,
    Color? color,
    double tracking = defaultTracking,
    TextDecoration? decoration,
    List<Shadow>? shadows,
    String? fontFamily,
    bool tabular = false,
  }) => TextStyle(
    // null 走 App 自带字体；歌词的「衬线 / 等宽」两档从这里换族名。
    fontFamily: fontFamily ?? family,
    fontSize: size,
    fontWeight: weight,
    height: lineHeight == null ? null : lineHeight / size,
    letterSpacing: tracking,
    color: color,
    decoration: decoration,
    shadows: shadows,
    fontFeatures: tabular
        ? const <FontFeature>[FontFeature.tabularFigures()]
        : null,
  );

  /// 给任意现成样式注入等宽数字特征（不覆盖已有的 fontFeatures）。
  static TextStyle withTabular(TextStyle style) => style.copyWith(
    fontFeatures: <FontFeature>[
      ...?style.fontFeatures,
      const FontFeature.tabularFigures(),
    ],
  );

  /// 与 MeiloX `appTypography(letterSpacing)` 一一对应的 Material 字号表。
  ///
  /// 只填 MeiloX 真正给出数值的那 12 档；display* 原文是裸 base（没有字号），
  /// 这里留空，谁用谁自己给 size，避免凭空造出「28 vs 34」的第三个数。
  static TextTheme textTheme([double tracking = defaultTracking]) {
    TextStyle s(double size, double lh, FontWeight w) =>
        style(size: size, lineHeight: lh, weight: w, tracking: tracking);
    return TextTheme(
      headlineLarge: s(34, 41, FontWeight.w700),
      headlineMedium: s(28, 34, FontWeight.w700),
      headlineSmall: s(22, 28, FontWeight.w700),
      titleLarge: s(20, 25, FontWeight.w600),
      titleMedium: s(17, 22, FontWeight.w600),
      titleSmall: s(15, 20, FontWeight.w600),
      bodyLarge: s(17, 22, FontWeight.w400),
      bodyMedium: s(15, 20, FontWeight.w400),
      bodySmall: s(13, 18, FontWeight.w400),
      labelLarge: s(17, 22, FontWeight.w600),
      labelMedium: s(12, 16, FontWeight.w500),
      labelSmall: s(10, 12, FontWeight.w500),
    );
  }

  // ── 页面里最常用的几档，给了名字就不用记 size/weight 组合 ──────────────
  /// iOS `largeTitle`：首页/发现/书库/设置的大标题。34 / Bold。
  static TextStyle largeTitle(double tracking) => style(
    size: 34,
    lineHeight: 41,
    weight: FontWeight.w700,
    tracking: tracking,
  );

  /// `title1`：详情页标题。28 / Bold。
  static TextStyle title1(double tracking) => style(
    size: 28,
    lineHeight: 34,
    weight: FontWeight.w700,
    tracking: tracking,
  );

  /// `title2`：卡片大标题。22 / Bold。
  static TextStyle title2(double tracking) => style(
    size: 22,
    lineHeight: 28,
    weight: FontWeight.w700,
    tracking: tracking,
  );

  /// `title3`：板块标题。20 / SemiBold。
  static TextStyle title3(double tracking) => style(
    size: 20,
    lineHeight: 25,
    weight: FontWeight.w600,
    tracking: tracking,
  );

  /// `headline`：行标题。17 / SemiBold。
  static TextStyle headline(double tracking) => style(
    size: 17,
    lineHeight: 22,
    weight: FontWeight.w600,
    tracking: tracking,
  );

  /// `body`：正文。17 / Regular。
  static TextStyle body(double tracking) =>
      style(size: 17, lineHeight: 22, tracking: tracking);

  /// `subheadline`：次要正文。15 / Regular。
  static TextStyle subheadline(double tracking) =>
      style(size: 15, lineHeight: 20, tracking: tracking);

  /// `footnote`：说明。13 / Regular。
  static TextStyle footnote(double tracking) =>
      style(size: 13, lineHeight: 18, tracking: tracking);

  /// `caption1`：角标。12 / Medium。
  static TextStyle caption1(double tracking) => style(
    size: 12,
    lineHeight: 16,
    weight: FontWeight.w500,
    tracking: tracking,
  );

  /// `caption2`：最小号。10 / Medium。
  static TextStyle caption2(double tracking) => style(
    size: 10,
    lineHeight: 12,
    weight: FontWeight.w500,
    tracking: tracking,
  );
}
