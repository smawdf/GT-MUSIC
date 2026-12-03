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

/// 浅色主题的选中块：纯净高亮白（Issue #6：彻底去掉 10% 灰黑带来的灰色感）。
///
/// 两档都是**纯白胶囊**，不再走「浅色黑 10% / 深色白 10%」的中性透镜 —— Apple
/// Music 的导航栏选中底就是一块干净的白色药丸。深色模式下它同样是亮白，所以
/// 选中图标 / 文字必须按**浅色底面**取动态色（见 `meilo_dock.dart`），否则
/// 浅亮粉彩压在白底上会发淡甚至隐形。
const Color kDockIndicatorLight = Color(0xFFFFFFFF);

/// 深色主题的选中块：清透纯白胶囊（0xF5 ≈ 96%，无灰色感）。
const Color kDockIndicatorDark = Color(0xF5FFFFFF);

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
