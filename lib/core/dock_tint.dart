/// 底栏「选中块」的颜色，以及换歌时的变色时长。
///
/// 出处 MeiloX `gla/glasmio-ui/src/main/java/io/github/neoruaa/glasmio/ui/GlassBottomBar.kt:789-793`：
///
/// ```kotlin
/// val indicatorBaseColor = if (isLight) Color.Black.copy(alpha = 0.10f)
///                          else Color.White.copy(alpha = 0.10f)
/// ```
///
/// 也就是说：**选中块本身是中性透镜，不带任何歌曲色**。歌曲色只出现在
/// `:1089` 的图标 tint 与 `:1127` 的 label `colorFilter` 上 ——
/// `tint = if (selected) colors.accent else colors.content`。
///
/// 这条分界被踩过两次，改之前先读：
///   1. 第一版把整条玻璃按封面色相染色（`dockGlassColor`），色相一冲就发灰；
///   2. 第二版给指示器染 accent 的浅彩、再把图标压暗，结果「选中之后太白了」。
///      错的不是深浅，是那里根本不该有颜色。
library;

import 'dart:ui' show Color, Rect;

/// 浅色主题的选中块：**半透白**（white α 0.30，`0x4D`）。
///
/// 历程：10% 黑（中性透镜）→ Issue #6 的实心纯白 → 2026-12-03 的半透白。
/// 实心白把底下那层液态玻璃（`kNavGlassLightTint` 47% 白 + 霜）整块盖住，
/// 选中格看起来像一块贴上去的白卡；半透白让玻璃从胶囊里透上来，胶囊只做
/// 「提亮 + 脱色」。库这边是普通 `DecoratedBox(color: indicatorColor)`
/// （`animated_glass_indicator.dart` 的 backgroundIndicator），α 原样生效、
/// 不会被二次增强，所以这里填多少就是多少。
const Color kDockIndicatorLight = Color(0x4DFFFFFF); // white @ 30%

/// 深色主题的选中块：**半透白**（white α 0.22，`0x38`）。
///
/// 深色玻璃自己只有 12% 白（`kNavGlassDarkTint`）外加 `bodyShade: 0.28`，
/// 同一 α 压上去的提亮幅度比浅色档大得多（30% 在深底 ≈ +64 级、在浅色彩底
/// ≈ +55 级），所以这里压到 22%：深色选中格是「玻璃里亮起一格」，不至于抢眼。
const Color kDockIndicatorDark = Color(0x38FFFFFF); // white @ 22%

Color dockIndicatorColor(bool dark) =>
    dark ? kDockIndicatorDark : kDockIndicatorLight;

/// 强调色过渡时长（MeiloX `Theme.kt: animateColorAsState(seedColor, tween(600))`）。
const Duration kDockTintFade = Duration(milliseconds: 600);

/// Tab 与玻璃边缘之间的内缩（源码 `Row.padding(4.dp)`，`GlassBottomBar.kt:840`）。
const double kDockItemInset = 4;

/// 单个 Tab 的宽度：内容宽减掉两侧内缩后等分。
double dockItemWidth(
  double barWidth,
  int count, {
  double inset = kDockItemInset,
}) {
  final inner = (barWidth - inset * 2).clamp(0.0, double.infinity);
  if (count <= 0) return inner;
  return inner / count;
}

/// 选中块的矩形。`index` 允许是小数 —— 滑动动画每帧调它一次。
Rect dockIndicatorRect({
  required double barWidth,
  required double barHeight,
  required int count,
  required double index,
  double inset = kDockItemInset,
}) {
  final w = dockItemWidth(barWidth, count, inset: inset);
  final h = (barHeight - inset * 2).clamp(0.0, double.infinity);
  final left = inset + w * index.clamp(0, count <= 0 ? 0 : count - 1);
  return Rect.fromLTWH(left, inset, w, h);
}
