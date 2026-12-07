/// 底部表共用的底衬与抓手（AM / MeiloX 口径）。
///
/// 从 lib/ui/sheet.dart 的 SheetPlate / SheetGrip 搬过来。抽屉底色只有两条路：
///
/// - 默认（且系统未要求减少动态效果、未开高对比度）走 Apple Music 式的
///   **半透明毛玻璃**：一层 26dp 模糊的 [BackdropFilter] + 半透明竖向渐变 +
///   顶边 0.5dp 柔光描边，底下的封面流光会自然透上来；底色不透明度随
///   `skin.glass_transparency` 在可读区间内小幅联动（越清透越薄）。
/// - 「减少动态效果」或高对比度下退回**全不透明纸面**（暗场墨底、亮场纸底），
///   零模糊、零离屏层。
///
/// 抽屉内的卡片通过 [IosSheetPlate.cardColor] / [IosSheetPlate.cardDividerColor]
/// 自动换成柔和半透明叠层，玻璃态与纯色态各有一份读数，不需要每个调用点自己判断。
library;

import 'dart:math' as math;
import 'dart:ui' show ImageFilter, TileMode, lerpDouble;

import 'package:flutter/material.dart';

import '../../core/liquid_glass.dart';
import '../../core/meilo_skin.dart';
import '../../core/motion.dart';
import '../../core/skin_controller.dart';

/// 让抽屉子树知道自己坐在哪种材质上：半透明磨砂 or 不透明纸面。
class _IosSheetSurfaceScope extends InheritedWidget {
  const _IosSheetSurfaceScope({
    required this.translucent,
    required super.child,
  });

  final bool translucent;

  @override
  bool updateShouldNotify(_IosSheetSurfaceScope oldWidget) =>
      oldWidget.translucent != translucent;
}

/// 抽屉内部的「底衬」：28dp 圆角 + 竖向渐变（玻璃态时是半透明渐变）。
class IosSheetPlate extends StatelessWidget {
  const IosSheetPlate({
    super.key,
    required this.dark,
    required this.child,
    this.radius = 28,
    this.colors,
    this.translucent,
  });

  final bool dark;
  final Widget child;
  final double radius;

  /// 指定渐变时用它；null 走 [colorsFor]。
  final List<Color>? colors;

  /// 是否走半透明毛玻璃。null = 自动判定
  /// （「减少动态效果」与系统高对比度下退回不透明）。
  final bool? translucent;

  /// 当前子树是否位于半透明磨砂抽屉内。
  static bool isTranslucentOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_IosSheetSurfaceScope>()
          ?.translucent ??
      false;

  /// 抽屉内的卡片底色：玻璃态给柔和半透明叠层（让底下的流光透上来），
  /// 否则仍是不透明白/深卡面。
  static Color cardColor(BuildContext context, bool dark) {
    if (!isTranslucentOf(context)) return MeiloSkin.card(dark);
    return dark
        ? Colors.white.withValues(alpha: 0.085)
        : Colors.white.withValues(alpha: 0.62);
  }

  /// 抽屉内的发丝线：玻璃态上比 [MeiloSkin.hairline] 更淡，避免在磨砂面上
  /// 划出一道硬线。
  static Color cardDividerColor(BuildContext context, bool dark) {
    if (!isTranslucentOf(context)) return MeiloSkin.hairline(dark);
    return dark
        ? Colors.white.withValues(alpha: 0.11)
        : Colors.black.withValues(alpha: 0.08);
  }

  /// 底衬色取自 [MeiloSkin.sheetGradient]（MeiloX sheet container =
  /// elevatedBackground：浅 #FFFFFF→#F2F2F7，深 #1C1C1E→#0A0A0A）。
  ///
  /// 早先这里是暖纸渐变 #FCFAF7→#F3EDE5 与墨蓝 #101319→#07090D：抽屉一拉
  /// 起来整屏偏黄或偏蓝，而页面是中性灰黑，两种底不在一个色系里。
  static List<Color> get darkColors => MeiloSkin.sheetGradient(true);
  static List<Color> get lightColors => MeiloSkin.sheetGradient(false);

  static List<Color> colorsFor(bool dark) => MeiloSkin.sheetGradient(dark);

  static Color textColor(bool dark) => MeiloSkin.text(dark);

  static Color mutedTextColor(bool dark) => MeiloSkin.sub(dark);

  /// 类级静态模糊核：sigma=14 + TileMode.clamp，采样核比 26 缩小 ~3.5 倍，
  /// 零重复创建；配合 62%–88% 渐变底衬观感同样柔和。
  static final ImageFilter _blur = ImageFilter.blur(
    sigmaX: 14,
    sigmaY: 14,
    tileMode: TileMode.clamp,
  );

  @override
  Widget build(BuildContext context) {
    // 只有「减少动态效果」与系统高对比度会退回不透明纸面：磨砂/纯色材质档
    // 已随 Issue #7 移除，不再有第三条暗路。
    final frosted =
        translucent ??
        (!Motion.reduced(context) &&
            !(MediaQuery.maybeOf(context)?.highContrast ?? false));

    // 抽屉底色不透明度随透明度参数小幅联动：越清透，底衬越薄（但始终留在
    // 可读区间内 —— 0.68/0.58 是「还能看清卡片文字」的下限）。
    final double t =
        (SkinScope.maybeOf(context)?.glassTransparency ?? kGlassTransparency)
            .clamp(0.0, 1.0)
            .toDouble();
    final double firstAlpha = dark
        ? lerpDouble(0.72, 0.58, t)!
        : lerpDouble(0.78, 0.68, t)!;
    final double lastAlpha = dark
        ? lerpDouble(0.80, 0.62, t)!
        : lerpDouble(0.88, 0.72, t)!;

    final base = colors ?? colorsFor(dark);
    final corner = BorderRadius.vertical(top: Radius.circular(radius));
    final surface = _IosSheetSurfaceScope(
      translucent: frosted,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: corner,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: frosted
                ? <Color>[
                    base.first.withValues(alpha: firstAlpha),
                    base.last.withValues(alpha: lastAlpha),
                  ]
                : base,
          ),
        ),
        child: child,
      ),
    );

    if (!frosted) return surface;

    // 顶边 0.5dp 柔光。只画顶边 —— BorderRadius 只接受**均匀** Border，
    // 写成 Border(top: ...) + borderRadius 会直接触发 Flutter 断言。
    final sheen = dark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.75);
    return ClipRRect(
      borderRadius: corner,
      child: BackdropFilter(
        filter: _blur,
        child: Stack(
          // passthrough：内容拿到的约束与原来的 DecoratedBox 完全一致
          // （loose 会把撑满高度的子树挤成内容高，抽屉会塌下去）。
          fit: StackFit.passthrough,
          children: [
            // 内层缓存：弹层 320ms/260ms 滑入滑出只平移缓存位图。
            RepaintBoundary(child: surface),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: IgnorePointer(
                child: SizedBox(height: 0.5, child: ColoredBox(color: sheen)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 抽屉顶端的抓手：40x4 的小胶囊。
///
/// 不用 Material 的 showDragHandle —— 它按弹层自己的矩形画，而我们的抽屉是
/// 28 圆角 + 渐变底衬，抓手会浮在圆角外的一条透明带上。自己画一条，位置可控。
class IosSheetGrip extends StatelessWidget {
  const IosSheetGrip({super.key, this.dark = true});

  /// 抓手的白/黑取决于底衬：暗底用白，亮底用黑（源码的 0.20 不透明度不变）。
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final ink = dark ? Colors.white : Colors.black;
    return SizedBox(
      height: 18,
      child: Center(
        child: Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: ink.withValues(alpha: 0.20),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}

/// 播放页三张底部表（简介 / 选集 / 定时）共用的高度基线：屏高 72%、封顶 620。
const double kIosSheetFraction = 0.72;
const double kIosSheetMaxHeight = 620;

double iosSheetHeight(BuildContext context) => math.min(
  MediaQuery.sizeOf(context).height * kIosSheetFraction,
  kIosSheetMaxHeight,
);

/// 全 App 统一的 iOS 模态抽屉入口。
///
/// 直接调 `showModalBottomSheet` 的每一处都得记住同一串「关掉 Material 的
/// 底色与阴影、换成 iOS 的弹出节奏」，漏一处就会出现一张白底方块从屏幕
/// 底部升起、圆角与我们的 [IosSheetPlate] 对不上。这里一次性收口：
///
/// - `backgroundColor: Colors.transparent` + `elevation: 0`：底衬交给
///   [IosSheetPlate]（毛玻璃 / 不透明纸面两条路都在它里面），不再叠一层
///   Material 面；
/// - `sheetAnimationStyle`：320ms 上、260ms 下（Apple Music 的抽屉节奏，
///   比 Material 默认的 250ms 更缓，收起更快 —— 收起时用户已经在看下一页）；
/// - 遮罩默认比 Material 的 `black54` 淡一档：iOS 用暗度表达层级，
///   不用一整块黑把底下的内容压死。
Future<T?> showIosModalSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool useSafeArea = false,
  Color? barrierColor,
  bool isDismissible = true,
  bool enableDrag = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    builder: builder,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: barrierColor ?? Colors.black.withValues(alpha: 0.32),
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 320),
      reverseDuration: Duration(milliseconds: 260),
    ),
  );
}
