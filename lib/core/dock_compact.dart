/// 底栏「普通 / 紧凑」两态的几何。
///
/// 出处 MeiloX `gla/glasmio-ui/src/main/java/io/github/neoruaa/glasmio/ui/GlassBottomBar.kt`：
/// 底栏不是两套组件，而是**一条 0→1 的 `compactProgress` 驱动连续形变**
/// （`:189-199` 的 `GlasmioNavigationBar(compactProgress, compactSize)`）。
/// 应用侧 `MainActivity.kt:722-726` 把「滚动的方向」折成一个 0/1 目标值，
/// 再用 `spring(stiffness = StiffnessMediumLow)` 跟上：
///
/// ```kotlin
/// val compactNavigationProgress = animateFloatAsState(
///     targetValue = if (shouldCompactNavigationBar) 1f else 0f, ...)
/// ```
///
/// 形变过程中同时发生五件事（这就是「两种状态」为什么不是两个组件）：
///
/// 1. 药丸宽 `lerp(满宽, compactSize, p)`、高 `lerp(60dp, compactSize, p)`（`:263-275`）；
/// 2. 指示块（10% 中性块）`1 - 1.5p` 先退干净（`:647-649`）；
/// 3. 未选中格（图标 + 文字）`1 - 1.35p` 退场，内容缩到 0.82 地板（`:421-459`）；
/// 4. 选中格**不淡出**：中心从自己那格 `lerp` 到药丸中心，图标从 28 收到 22（`:466-478`）；
/// 5. p ≥ 0.74 之后整条只剩那颗图标，点击语义从「切 Tab」变成「展开」（`:948-963`）。
///
/// 这份文件只放常量与纯函数，好处是数字能被单测钉住
/// （见 `test/dock_compact_test.dart`），也给 `lib/ui/meilo_dock.dart` 减负。
library;

import 'dart:math' as math;
import 'dart:ui' show Rect, lerpDouble;

import 'package:flutter/animation.dart' show Curves;

import 'meilo_skin.dart';

/// 紧凑态**胶囊**（迷你条）的高度：与 `MeiloSkin.miniHeight` 同口径。
///
/// 注意它只是「并进同一行的那根迷你条」的高度，不是紧凑圆的外径 ——
/// 后者见 [kDockCompactDiameter]。历史上这个常量被当成紧凑圆的边长用过，
/// 于是整条底栏在合并时会被**缩小**（2026-11-17 用户比对参考机后否掉）。
const double kDockCompactSize = 44;

/// 展开态药丸高度（源码 `NavigationBarSurfaceHeight`，`GlassBottomBar.kt:113`）。
const double kDockExpandedHeight = 60;

/// 紧凑态那颗圆的**外径**：与迷你播放条同高（50），合并时整条底栏一起缩到 50。
///
/// 历史：2026-11-17 是「满尺寸圆 60 + 播放条 60」，理由是缩小的那一帧玻璃被压小、
/// 边缘露背景；2026-11-23 播放条压到 50 之后，YG 要求「合并也变成 50，就是导航栏
/// 缩小成和播放条一样高的」—— 一行三件（选中的 Tab 圆 / 播放条 / 搜索圆）统一 50。
///
/// 「露底那一帧白」的根因是**逐帧改尺寸**，而这两颗圆是常驻挂载、只做透明度交叉的
/// 固定尺寸件（见 `lib/ui/meilo_dock.dart` 的 `_CompactGlassCircle`），尺寸恒定，
/// 所以不会复现。
const double kDockCompactDiameter = MeiloSkin.dockMiniHeight;

/// 指示块开始退场的进度，同时也是「点击语义切换」的分界（`:151`）。
const double kDockCompactFadeStart = 0.74;

/// 指示块彻底落定的进度（`:152`）。
const double kDockCompactFadeEnd = 0.98;

/// 内容缩放的地板（`:153`）：再缩图标就糊了，剩下的交给透明度。
const double kDockCompactScaleFloor = 0.82;

/// 紧凑态图标尺寸（源码 `CompactBottomControlIconSize`，`:110`）。
const double kDockCompactIcon = 22;

/// 形变时长。源码是弹簧（`StiffnessMediumLow`，无回弹），这里用同感觉的
/// 缓出 320ms：够快，手指还没离开屏幕就已经收完。
const Duration kDockCompactDuration = Duration(milliseconds: 320);

/// 「回到顶部」的判定容差（逻辑像素）。
///
/// `pixels` 落在 `min + 该值` 以内就算停在顶部：iOS 风格的回弹会把位置顶到
/// 负数一侧、系统也可能停在 0.4px 这种小数上，都要当成「在顶部」，否则
/// 用户明明拉回了顶端，底栏却不肯摊开。
const double kDockTopSlop = 2;

/// 离开顶部多远才真正并成一行（逻辑像素）。
///
/// 与 [kDockTopSlop] 之间留一段「不动区」：手指轻碰、内容几像素的抖动不该让
/// 底栏在两种形态之间来回跳。真往下翻出去了才收。
const double kDockMergeAfter = 24;

/// 药丸宽度：满宽 ↔ [kDockCompactSize]。
double dockSurfaceWidth(double expandedWidth, double progress) =>
    lerpDouble(expandedWidth, kDockCompactSize, progress.clamp(0.0, 1.0))!;

/// 药丸高度：展开高 ↔ [kDockCompactSize]。
double dockSurfaceHeight(
  double expandedHeight,
  double progress, {
  double compact = kDockCompactSize,
}) => lerpDouble(expandedHeight, compact, progress.clamp(0.0, 1.0))!;

/// 展开态指示块的透明度：p = 0.667 就退干净（`:647-649` 的 `1 - 1.5p`）。
double dockIndicatorAlpha(double progress) =>
    (1 - progress * 1.5).clamp(0.0, 1.0);

/// 未选中格的透明度：p = 0.74 退干净（`:421-423` 的 `1 - 1.35p`）。
double dockTabAlpha(double progress) => (1 - progress * 1.35).clamp(0.0, 1.0);

/// 格子内容的缩放：p = 0.18 之后压在 [kDockCompactScaleFloor] 上（`:455-459`）。
double dockTabScale(double progress) =>
    (1 - progress).clamp(kDockCompactScaleFloor, 1.0);

double _fastOutSlowIn(double t) => Curves.fastOutSlowIn.transform(t);

/// 紧凑指示块的可见度（`:161-166`）：0.74 之前恒为 1，之后按 FastOutSlowIn 退。
///
/// 我们这边没有那颗「透明交互盒」，但这个曲线同时被选中格的后段补偿复用。
double dockCompactFadeProgress(double progress) =>
    progress <= kDockCompactFadeStart
    ? 0
    : _fastOutSlowIn(
        ((progress - kDockCompactFadeStart) / (1 - kDockCompactFadeStart))
            .clamp(0.0, 1.0),
      );

/// 选中格的后段补偿（`:466-478`）：把 28 的图标一路收到紧凑态的 22。
///
/// 用的是「0.74 → 1」的晚段曲线，而不是 0.98 —— 图标尺寸必须连续，
/// 0.98 那条只给透明交互盒落定用。
double dockLateIconScale(
  double progress, {
  double compactIcon = kDockCompactIcon,
  double expandedIcon = 28,
}) {
  final late = dockCompactFadeProgress(progress);
  // 目标是「紧凑口径 = 22 / 0.82 地板」，因为外层还有一道 dockTabScale。
  final target = (compactIcon / expandedIcon) / kDockCompactScaleFloor;
  return lerpDouble(1, target, late)!;
}

/// 一格的矩形（相对药丸左上角，已含 4dp 内缩）。
///
/// 与源码 `:543-559` 同构：格子宽 `lerp(展开宽, 紧凑宽, p)`，步长按**当前**
/// 药丸内宽重新分配 —— p=0 时退化成等分，正好是今天的样子。
Rect dockTabRect({
  required double expandedWidth,
  required double surfaceWidth,
  required int count,
  required int index,
  required double progress,
  required double itemHeight,
  double inset = 4,
  double compact = kDockCompactSize,
}) {
  final contentWidth = (surfaceWidth - inset * 2).clamp(0.0, double.infinity);
  final expandedItem = count <= 0
      ? contentWidth
      : (expandedWidth - inset * 2) / count;
  final compactItem = (compact - inset * 2).clamp(1.0, double.infinity) / count;
  final itemWidth = lerpDouble(
    expandedItem,
    compactItem,
    progress.clamp(0.0, 1.0),
  )!;
  final step = count > 1 ? (contentWidth - itemWidth) / (count - 1) : 0.0;
  return Rect.fromLTWH(inset + step * index, inset, itemWidth, itemHeight);
}

/// 一格的横向中心。p=0 时等于等分中心，p=1 时收敛到药丸中心。
double dockTabCenter({
  required double expandedWidth,
  required double surfaceWidth,
  required int count,
  required int index,
  required double progress,
  double inset = 4,
}) {
  final expandedItem = count <= 0 ? 0.0 : (expandedWidth - inset * 2) / count;
  final expandedCenter = inset + expandedItem * (index + 0.5);
  return lerpDouble(
    expandedCenter,
    surfaceWidth / 2,
    progress.clamp(0.0, 1.0),
  )!;
}

/// 滚动位置 → 底栏该做什么。抽成纯函数，Shell 那边只负责转给 morph 控制器。
///
/// **只看位置，不看方向**（2026-11-17 用户口径）：
/// - 页面停在顶部 → 展开成两行（迷你条独占一行 + 满宽四格）；
/// - 只要往下翻出去了 → 并成一行（左圆 + 迷你条 + 右搜索圆）；
/// - 往上滑不再等于展开 —— 那会在内容往上走的时候把底栏顶高，和手势反着来。
///
/// 两段阈值之间是「不动区」：轻碰与几像素抖动不会让底栏来回跳。
enum DockScrollIntent { none, collapse, expand }

DockScrollIntent dockPosIntent({
  required double pixels,
  required double min,
  required bool compact,
  double topSlop = kDockTopSlop,
  double mergeAfter = kDockMergeAfter,
}) {
  final fromTop = pixels - min;
  final bool? wantCompact;
  if (fromTop <= topSlop) {
    wantCompact = false; // 回到顶部：摊成两行
  } else if (fromTop >= mergeAfter) {
    wantCompact = true; // 真翻出去了：并成一行
  } else {
    wantCompact = null; // 不动区：保持现状
  }
  if (wantCompact == null || wantCompact == compact) {
    return DockScrollIntent.none;
  }
  return wantCompact ? DockScrollIntent.collapse : DockScrollIntent.expand;
}

/// 手动展开底栏后，滚动这一帧该怎么处理「自动收起」。
///
/// 场景（问题 #16）：底栏收成一枚圆之后，用户点左侧圆钮展开；此时列表往往
/// 还在惯性滑行（ballistic fling），下一帧 `ScrollUpdateNotification` 的
/// `pixels >= 24` 又会把底栏强行收回去，看起来像「点了没反应 / 弹一下就缩」。
///
/// 规则：
/// - 回到顶部 → [DockManualHold.reset]：这次手动展开的使命结束，回到正常口径；
/// - 惯性帧（[fingerDown] 为 false）→ [DockManualHold.hold]：绝不重新折叠；
/// - 真实手指继续往回滚（`pixels` 变小）→ [DockManualHold.hold]：展开态保持；
/// - 真实手指从按下点**继续往下滚入内容** `>= [mergeAfter]`（`pixels` 变大）
///   → [DockManualHold.release]：用户明确要把内容往下翻、底栏让位，这时才
///   允许重新折叠。
///
/// 符号方向：`pixels` 随「内容往上滑」变大。手动展开之后想收回底栏，用户要
/// 做的是**继续往下滚**（同一个方向再推一把），所以判据是 `pixels - start`；
/// 写成 `start - pixels` 会把方向弄反 —— 手指往回滚（用户其实想看上面）时
/// 底栏反而缩回去，继续往下滚却永远展着。
enum DockManualHold { none, hold, release, reset }

DockManualHold dockManualHold({
  required bool manuallyExpanded,
  required double pixels,
  required double min,
  required bool fingerDown,
  double? dragStartPixels,
  double topSlop = kDockTopSlop,
  double mergeAfter = kDockMergeAfter,
}) {
  if (!manuallyExpanded) return DockManualHold.none;
  if (pixels - min <= topSlop) return DockManualHold.reset;
  // 惯性滑行帧没有 dragDetails：位置再深也不许把底栏收回去。
  if (!fingerDown) return DockManualHold.hold;
  final start = dragStartPixels;
  if (start == null) return DockManualHold.hold;
  // 手指继续往下滚 = 内容继续上翻 = pixels 变大，滚出 mergeAfter 才交还自动收起。
  return pixels - start >= mergeAfter
      ? DockManualHold.release
      : DockManualHold.hold;
}

/// 紧凑态时迷你条该占的横向边界（相对整条底栏的左右内缩）。
///
/// 左右**对称**：两侧都让出「紧凑圆 [kDockCompactDiameter] + 一道缝」。
///
/// 右侧以前只让 60（= 搜索圆外径、没有缝），实机看就是胶囊贴着搜索圆、
/// 左边却空 8dp —— 两边不等宽（2026-11-18 用户指出）。现在两边同口径。
({double left, double right}) dockCompactMiniBounds(double gap) =>
    (left: kDockCompactDiameter + gap, right: kDockCompactDiameter + gap);

/// 迷你条左端那半圆里，方封面能落脚的最靠左位置。
///
/// 胶囊左端是半径 `height / 2` 的半圆，方封面用固定内距就会在高度变化后顶到
/// 弧线外 —— 2026-11-23 YG 在 50 高的条上看到 36 的封面「超出了」：8dp 内距
/// 下封面左上角到圆心只剩 0.2dp，等于压在弧线上。这里按几何反解：
///
/// ```text
/// 圆心 (r, r)，方封面左上角 (L, (h - s) / 2)，要落在半径 (r - clearance) 的圆内
/// (r - L)² + (s / 2)² ≤ (r - clearance)²
/// L ≥ r - sqrt((r - clearance)² - (s / 2)²)
/// ```
///
/// 44 / 28 的老尺寸代进去是 10.7：源码 `MiniPlayer.kt` 写死 8dp，四角离弧线
/// 只剩 2.2dp，缩到 50 高的小条上就贴住了。这里把「写死 8dp」换成「弧内留
/// [clearance] 的呼吸」，尺寸一换自动跟上。
///
/// 封面大到连安全圆都塞不下时返回 0（贴边，剩下的交给裁剪），不返回负数。
double miniCoverInset({
  required double height,
  required double coverSize,
  double clearance = 4,
}) {
  final r = height / 2;
  final half = coverSize / 2;
  final safe = r - clearance;
  final t = safe * safe - half * half;
  if (t <= 0) return 0;
  return r - math.sqrt(t);
}

/// 页面滚动能不能驱动底栏收/展。
///
/// 紧凑态的**定义**就是「迷你条 + 四格」并成一行：收缩省下的那截高度是
/// 留给迷你条的。没有迷你条可并时收起来只剩「左 home 圆 + 右搜索圆」两枚
/// 孤圆 —— 中间空一大块，圆还压在内容上（2026-11-03 首页实拍就是这个形态，
/// 见 build/bug_bottom.png）。所以没有迷你条时一票否决，底栏恒为展开的四格。
bool dockScrollAllowed({required bool miniPlayerVisible}) => miniPlayerVisible;
