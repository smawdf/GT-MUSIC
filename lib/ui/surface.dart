import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import 'ios/kit.dart';
import 'pressable.dart';

/// 纸面基底 —— 液态玻璃只允许出现在「迷你播放条」和「底部导航栏」。
///
/// 其余所有容器（榜单卡、空态卡、分段控件、药丸、抽屉按钮、Toast）一律走
/// 不透明纸面：一层实色 + 一根发丝边 + 极轻投影。理由不是审美偏好 ——
/// 玻璃把背后画面当底纹，正文压上去的对比度取决于**用户滚到哪一行**，
/// 那是没法用测试锁住的东西；纸面的对比度是常量。
class SurfaceTone {
  const SurfaceTone._(this.fill, this.border, this.shadow, this.muted);

  final Color fill;
  final Color border;
  final List<BoxShadow> shadow;
  final Color muted;

  /// 浅色纸面。**色值不再存在这里**：填色 / 描边 / 次级文字全部取自
  /// [MeiloSkin]，和卡片、分组列表、分段控件是同一组 token。
  ///
  /// 早先这里是暖象牙 #FCFAF7 + 墨蓝 #1F2329（纸面时代自己量的一套）。
  /// 页面底色是 #F2F2F7 冷灰，暖象牙压上去色相偏黄 —— 搜索页的药丸因此
  /// 和设置页的卡片看着不是同一种白，那正是两套色板的残留。
  static SurfaceTone get paper => _tone(false);
  static SurfaceTone get ink => _tone(true);

  static SurfaceTone _tone(bool dark) =>
      SurfaceTone._(MeiloSkin.fill(dark), MeiloSkin.stroke(dark), [
        BoxShadow(
          color: Colors.black.withValues(alpha: dark ? 0.40 : 0.06),
          blurRadius: dark ? 16 : 14,
          offset: Offset(0, dark ? 6 : 4),
        ),
      ], MeiloSkin.faint(dark));

  static SurfaceTone of(BuildContext context, {bool? dark}) {
    final isDark = dark ?? (Theme.of(context).brightness == Brightness.dark);
    return _tone(isDark);
  }
}

/// 不透明卡片，替代原来的玻璃卡。
class SurfaceCard extends StatelessWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.padding,
    this.radius = 20,
    this.dark,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double radius;
  final bool? dark;

  @override
  Widget build(BuildContext context) {
    final tone = SurfaceTone.of(context, dark: dark);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tone.fill,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: tone.border),
        boxShadow: tone.shadow,
      ),
      child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
    );
  }
}

/// 主行动按钮：实色药丸，一屏只允许出现一个 —— 它回答"现在最该做什么"。
///
/// 之前全站没有主按钮：空态里的「重试」是一枚 14px 的 `TextButton`，
/// 与页脚「全部书目」这类纯导航文字长得一模一样，看不出哪个是出路。
class SurfaceActionButton extends StatelessWidget {
  const SurfaceActionButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.color,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  /// 默认品牌色；传封面 accent 可以让按钮跟着当前这本书走。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    // 强调钮默认吃皮肤强调色（外观页选什么就是什么），不再写死一支暖玫红。
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fill = onPressed == null
        ? MeiloSkin.faint(isDark)
        : (color ?? iosAccent(context));
    // 前景跟着填充色走：强调色被换成浅色（比如亮黄/浅绿）时白字会糊在底上，
    // MeiloAccent.content 会按亮度自动选黑或白。
    final fg = MeiloAccent.content(fill);
    final glyph = icon;
    return Pressable(
      onTap: onPressed,
      builder: (context, pressed) => AnimatedContainer(
        duration: Motion.press,
        curve: Curves.easeOut,
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: fill.withValues(alpha: pressed ? 0.18 : 0.30),
              blurRadius: pressed ? 8 : 16,
              offset: Offset(0, pressed ? 2 : 6),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (glyph != null) ...[
              Icon(glyph, size: 18, color: fg),
              const SizedBox(width: 8),
            ],
            // 强调钮的标签：字号走 MeiloType 的副标题档，字间距全局同一把尺子
            // （以前这里写死 0.2，外观页调字间距时全站只有这个钮不跟着动）。
            Text(
              label,
              style: MeiloType.subheadline(iosTracking(context))
                  .copyWith(fontWeight: FontWeight.w700, color: fg),
            ),
          ],
        ),
      ),
    );
  }
}

/// 药丸标签：未选中 = 纸面白底发丝边，选中 = 实色（由 [selectedColor] 给）。
class SurfaceChip extends StatelessWidget {
  const SurfaceChip({
    super.key,
    required this.label,
    this.icon,
    this.selected = false,
    this.selectedColor,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    this.labelStyle,
    this.semanticLabel,
    this.dark,
    this.maxWidth,
  });

  final String label;
  final Widget? icon;
  final bool selected;
  final Color? selectedColor;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final TextStyle? labelStyle;
  final String? semanticLabel;
  final bool? dark;

  /// 最大宽度上限：既防止超长词在 360dp 窄屏撑爆 `RenderFlex`，也确保放进
  /// 横向 `ListView` 等无界父级时 `Flexible` 仍有有限宽度约束。
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final tone = SurfaceTone.of(context, dark: dark);
    // 未指定选中色时跟全局强调色走（现在是墨色，不再是写死的玫红）。
    final fill = selected ? (selectedColor ?? iosAccent(context)) : tone.fill;
    final border = selected ? Colors.transparent : tone.border;
    final screenWidth = MediaQuery.maybeSizeOf(context)?.width ?? 360.0;
    final effectiveMaxWidth =
        maxWidth ?? math.max(120.0, screenWidth - 32.0);

    final body = AnimatedContainer(
      duration: Motion.fast,
      curve: Curves.easeOut,
      constraints: BoxConstraints(maxWidth: effectiveMaxWidth),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Padding(
        padding: padding,
        child: AnimatedDefaultTextStyle(
          duration: Motion.fast,
          curve: Curves.easeOut,
          style: labelStyle ?? DefaultTextStyle.of(context).style,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[icon!, const SizedBox(width: 4)],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (onTap == null) {
      return Semantics(
        label: semanticLabel ?? label,
        button: false,
        child: body,
      );
    }
    return Semantics(
      label: semanticLabel ?? label,
      button: true,
      child: Pressable(
        onTap: onTap,
        builder: (context, pressed) => AnimatedOpacity(
          duration: Motion.press,
          opacity: pressed ? 0.68 : 1,
          child: body,
        ),
      ),
    );
  }
}

/// 圆形图标按钮，替代玻璃按钮。
class SurfaceIconButton extends StatelessWidget {
  const SurfaceIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.size = 32,
    this.iconSize = 18,
    this.semanticLabel,
    this.dark,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;
  final String? semanticLabel;
  final bool? dark;

  @override
  Widget build(BuildContext context) {
    final tone = SurfaceTone.of(context, dark: dark);
    // 视觉尺寸与命中区分离：圆还是 36，手指能点的范围至少 44×44。
    // 圆本身放在 Center 里，所以变大的是透明留白，玻璃圆的观感与位置不变。
    final hit = math.max(size, 44.0);
    return Semantics(
      label: semanticLabel,
      button: true,
      child: Pressable(
        onTap: onPressed,
        builder: (context, pressed) => SizedBox(
          width: hit,
          height: hit,
          child: Center(
            child: AnimatedScale(
              duration: Motion.press,
              curve: Curves.easeOut,
              scale: pressed ? 0.92 : 1,
              child: SizedBox(
                width: size,
                height: size,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: tone.fill,
                    shape: BoxShape.circle,
                    border: Border.all(color: tone.border),
                  ),
                  child: Center(
                    child: IconTheme.merge(
                      data: IconThemeData(size: iconSize),
                      child: icon,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 分段控件：选中块是一枚**滑动**的胶囊，不是各格自己变色。
///
/// 数值照抄 MeiloX/Glasmio 的 iOS 分段控件（源码出处见各字段注释）：
/// 轨道 32dp、内距 2dp、指示胶囊 28dp 高、切换走 spring(ζ=1.0, k=1000)
/// ≈ 220ms 落定。早先这里是 44dp 轨道 + 4dp 内距（纸面时代自己量的），
/// 45dp 高的控件在 MeiloX 那套 17/22 行距里会顶掉整页节奏。
///
/// 三个刻意的取舍：
/// - 胶囊位置交给 [AnimatedAlign] 补间，切换是「滑过去」而不是原地闪一下；
/// - 胶囊宽度按槽位算，2 档 / 3 档共用同一份实现；
/// - 整段标签挂 [AnimatedSwitcher]，计数变了（「收藏 (2)」→「(3)」）会淡入
///   一次 —— 用户能看见自己刚按下那一下被记下了。
class SurfaceSegmented extends StatelessWidget {
  const SurfaceSegmented({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
    this.height = 32,
    this.selectedTextStyle,
    this.unselectedTextStyle,
    this.dark,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final double height;
  final TextStyle? selectedTextStyle;
  final TextStyle? unselectedTextStyle;
  final bool? dark;

  /// 轨道与指示胶囊之间的留白。Glasmio `GlassControls.kt` 的分段控件是 2dp：
  /// 32 轨道 − 2×2 = 28 指示胶囊（`SegmentedIndicatorHeight = 28`）。
  static const double _inset = 2;

  /// 切换时长：源码 `spring(dampingRatio = 1.0f, stiffness = 1000f)` 的临界阻尼
  /// 落定时间约 220ms（ζ=1 时无过冲，读数取 2.2/√k 秒）。
  static const Duration _slide = Duration(milliseconds: 220);

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? (Theme.of(context).brightness == Brightness.dark);
    final count = labels.isEmpty ? 1 : labels.length;
    // iOS 分段控件的指示块就是一张**纯色**小卡（深色 surfaceBright / 浅色白），
    // 靠 1dp 投影与轨道拉开层次；渐变会让它在纯黑页面上显得脏。
    final pillColor = MeiloSkin.segmentThumb(isDark);

    return Container(
      height: height,
      padding: const EdgeInsets.all(_inset),
      decoration: BoxDecoration(
        // 轨道底：GlassTokens `segmentedControlBackground`
        // （深 白@0.12 / 浅 0x1F767680），不是纸面色。
        color: MeiloSkin.segmentTrack(isDark),
        borderRadius: BorderRadius.circular(height / 2),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final slot = constraints.maxWidth / count;
          final alignX = count == 1
              ? 0.0
              : (selectedIndex / (count - 1)) * 2 - 1;
          final reduced = Motion.reduced(context);
          return Stack(
            children: [
              AnimatedAlign(
                alignment: Alignment(alignX, 0),
                duration: Motion.of(context, _slide),
                curve: Motion.springSettle,
                child: Container(
                  width: slot,
                  height: height - _inset * 2,
                  decoration: BoxDecoration(
                    // SegmentedIndicatorHeight = 28dp → 圆角 = 高/2，永远全圆。
                    borderRadius: BorderRadius.circular(
                      (height - _inset * 2) / 2,
                    ),
                    color: pillColor,
                    border: Border.all(
                      color: Colors.white.withValues(
                        alpha: isDark ? 0.16 : 0.72,
                      ),
                      width: 0.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: isDark
                            ? const Color(0x52000000)
                            : const Color(0x1A000000),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < labels.length; i++)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: i == selectedIndex,
                        child: Pressable(
                          onTap: () {
                            if (i != selectedIndex) {
                              HapticFeedback.selectionClick();
                            }
                            onSelected(i);
                          },
                          builder: (context, pressed) => AnimatedScale(
                            scale: pressed && !reduced ? 0.94 : 1,
                            duration: Motion.of(context, Motion.press),
                            curve: Curves.easeOutCubic,
                            child: Center(
                              child: AnimatedDefaultTextStyle(
                                duration: Motion.of(context, Motion.base),
                                curve: Curves.easeOut,
                                style:
                                    (i == selectedIndex
                                        ? selectedTextStyle
                                        : unselectedTextStyle) ??
                                    MeiloType.subheadline(iosTracking(context)),
                                child: AnimatedSwitcher(
                                  duration: Motion.base,
                                  switchInCurve: Curves.easeOut,
                                  switchOutCurve: Curves.easeIn,
                                  child: Text(
                                    labels[i],
                                    key: ValueKey<String>(labels[i]),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 不透明 Toast：深墨药丸 + 白字，压一层柔光投影。替代玻璃 Toast。
class SurfaceToast extends StatelessWidget {
  const SurfaceToast({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: MeiloSkin.toastFill(isDark),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: MeiloSkin.stroke(isDark)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 18,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: MeiloType.subheadline(iosTracking(context))
              .copyWith(color: Colors.white, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
