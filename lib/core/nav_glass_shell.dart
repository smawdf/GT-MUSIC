import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'liquid_glass.dart';
import 'meilo_skin.dart';
import 'skia_glass.dart';

/// 底栏与迷你播放条共用的导航玻璃壳。
///
/// 出口只有两条：
/// * 默认 —— 下面的 [_NavGlassSurface]：库的 `GlassContainer`
///   （或 Skia 自采样面），折射 + 边高光 + 色散全开，厚度与通透度由
///   [navGlass] 的 `refraction` / `transparency` 两个连续参数决定；
/// * 系统无障碍「高对比度」—— [SolidNavSurface]：跟随主题色板的实色胶囊 +
///   0.5dp 描边，零模糊、零离屏层（保底可读性，不是用户可选材质）；
/// * 形变途中（[flat]）—— [FlatNavSurface]：一层 srcOver 渐变，见 [navGlassFlat]。
///
/// 磨砂 / 纯色两档已随 Issue #7 移除：它们只是折射强度与透明度的两个端点，
/// 不再是一条独立的渲染路径。
///
/// 底栏和迷你条本来是同一种材质，但各写一遍就会漂：m21498 用户把两条摆在
/// 一起比，说迷你条「不像底部那条玻璃」。现在两块都走这里，材质只有一个
/// 来源：调用方传进来的 [LiquidGlassSettings]（见 `liquid_glass.dart` 的
/// [navGlass]），或直接传 [refraction] / [transparency] 让壳现算一份。
///
/// 这层壳自己**不再画任何东西**：容器色、内阴影、边高光、体色压暗、外投影
/// 全是组件参数。以前为了还原 iOS 的观感，我们在这块面上手绘了 luminosity
/// 叠色 / multiply+screen 内阴影 / plus 边高光三层，代价是每帧高级混合模式
/// 都要重抓底图 —— 形变期 35–43ms/帧。改由组件出材质之后，形变期只要用
/// [navGlassFlat] 把这一层换成 [FlatNavSurface] 就够了。
///
/// [quality] 默认 `premium`；形变途中传 [navGlassQuality] 的结果降档。
///
/// `premium` 是「抓一张背景纹理 → 每帧按新尺寸重新采样」的路径，玻璃面的
/// 尺寸一变就得整块重抓：720×1280 的雷电模拟器上实测每帧 40–52ms，底栏
/// 收/展连续 9 帧就掉到 20fps 以下（用户报的「合并和展开卡顿」）。
/// `standard` 走轻量 fragment shader，不抓纹理（库自己的注释：快 5–10 倍），
/// 320ms 里肉眼看不出材质差别；落到两端必须回 `premium`，静止态的描边、
/// 凹面、paraxial 透镜带只有 premium 有。
GlassQuality navGlassQuality(double progress) =>
    progress > 0.001 && progress < 0.999
    ? GlassQuality.standard
    : GlassQuality.premium;

/// 形变途中改画 [FlatNavSurface]：不进 [GlassContainer]，一层 srcOver 渐变
/// 顶替静止态的三层。
///
/// 两条实测结论（gt2 720×1280 / Skia / adreno，底栏收展 320ms），测的是旧版
/// 那三层自绘材质，结论对现在的组件材质同样成立（玻璃面每帧换尺寸就要重采样）：
/// 1. **降档没用**。库在 Skia 下无论 premium 还是 standard 都退化成
///    BackdropFilter 路径（`glass_effect.dart` 里 `isImpeller && quality ==
///    premium` 不成立），档位只改参数不改机制 —— 全站强制 flat、连玻璃都
///    不挂的那一版仍是 27–36ms/帧。
/// 2. **元凶是高级混合模式**。静止态那三层里 `BlendMode.luminosity`（叠色
///    第一层，非可分离）、`multiply`/`screen`（内阴影）、`plus`（边高光）
///    都要先把「画布上已经有什么」抓成底图才能算；这块面又每帧换尺寸，
///    于是每帧重新抓底 + 重开 saveLayer。对照实验：同一几何、同一子树，把
///    三层换成一块纯色 = 1.0ms/帧满 60fps，装回三层 = 27–36ms/帧。
///
/// 所以形变期只允许 srcOver：亮度、内阴影、边高光全折进一条上下渐变。
/// 320ms 的过渡里这点差别看不出来，落到两端立刻回 premium 真玻璃。
bool navGlassFlat(double progress) => progress > 0.001 && progress < 0.999;

Widget navGlassShell({
  required bool dark,
  LiquidGlassSettings? settings,
  double? refraction,
  double? transparency,
  required BorderRadius radius,
  required Widget child,
  double? width,
  double? height,
  GlassQuality quality = GlassQuality.premium,
  bool flat = false,
  double press = 0,
}) {
  // 需要 context 的三件事（现算折射 / 透明度、高对比度兜底）都收在这个
  // Builder 里：壳本身没有 context 参数，而调用方多数已经把 settings 算好
  // 了 —— 只在真需要时多包一层，布局与子树完全不变。
  return Builder(
    builder: (BuildContext context) {
      // 形变途中：一层 srcOver 渐变顶替整块玻璃材质，**也不挂投影**。
      //
      // 那块 15dp 模糊的投影同样是每帧重做的离屏层（尺寸逐帧变），实测它在
      // 形变期还要多付 10–15ms/帧；α0.02、模糊 15dp 的投影在 320ms 里本来也
      // 看不见，落地一帧回 premium 时就连投影一起回来。
      if (flat) {
        return SizedBox(
          width: width,
          height: height,
          // RepaintBoundary 是这一支的命门：没有它，这块面的每帧重画会把父层
          // （整条底栏所在的 Stack）一起标脏，连带整页重栅格。
          child: RepaintBoundary(
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                FlatNavSurface(radius: radius, dark: dark),
                child,
              ],
            ),
          ),
        );
      }
      // 系统无障碍「高对比度」：唯一还允许退回实心面的场合。壳不再接受
      // 用户可选的磨砂 / 纯色档，这里只是保底可读性。
      if (MediaQuery.maybeOf(context)?.highContrast ?? false) {
        return SolidNavSurface(
          radius: radius,
          dark: dark,
          width: width,
          height: height,
          child: child,
        );
      }
      // 传了折射 / 透明度就现算一份（外观页预览走这条），否则直接用调用方
      // 算好的 settings（底栏 / 迷你条在同一个 context 里已经算过一次）。
      final LiquidGlassSettings effective =
          (refraction == null && transparency == null && settings != null)
          ? settings
          : navGlass(
              context,
              dark: dark,
              refraction: refraction,
              transparency: transparency,
            );

      // 按住时的「通电」就地发生在这块玻璃上：抬它自己的厚度 / 折射 / 高光 /
      // 体色，**不往里面塞第二块玻璃**（嵌套会把子层画到父层的 backdrop pass
      // 之外，见 pressLens 那段注释）。
      //
      // 形变期（flat）不接 press：那一支是纯 srcOver 渐变，没有光学可抬，硬改
      // settings 也不会有任何像素变化。
      return _NavGlassSurface(
        dark: dark,
        settings: navGlassPress(effective, press),
        radius: radius,
        width: width,
        height: height,
        quality: quality,
        child: child,
      );
    },
  );
}

/// 静止态那块玻璃：**Impeller 走库的 [GlassContainer]，Skia 走自采样面**。
///
/// 为什么必须分岔（根因在 lib/core/skia_glass.dart 顶注释，这里只复述结论）：
/// 库在无 Impeller 的引擎上把 quality: premium 静默降级成轻量档，而轻量档
/// 没有 backgroundKey 时只剩 frost + rim，没有边缘折射也没有色散 —— 那正是
/// 用户反复说的「液态玻璃效果一直不对」。
///
/// 分岔判据 [skiaGlassNeedsSampling] 只在「Skia 且上下文里真的有背景纹理」
/// 时成立；拿不到纹理（独立页、测试里裸 pump、播放页里的局部玻璃）就退回
/// 库的实现，行为与接线前逐像素一致。
class _NavGlassSurface extends StatelessWidget {
  const _NavGlassSurface({
    required this.dark,
    required this.settings,
    required this.radius,
    required this.quality,
    required this.child,
    this.width,
    this.height,
  });

  final bool dark;
  final LiquidGlassSettings settings;
  final BorderRadius radius;
  final GlassQuality quality;
  final Widget child;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final frame = SkiaGlassBackdrop.maybeOf(context);
    if (frame == null || !skiaGlassNeedsSampling) {
      return GlassContainer(
        width: width,
        height: height,
        shape: LiquidRoundedSuperellipse(borderRadius: radius.topLeft.y),
        // premium：库的 standard 路径只近似 blur 与一点高光，描边 / 凹面 /
        // paraxial 透镜带全是 premium-only。
        quality: quality,
        useOwnLayer: true,
        settings: settings,
        child: child,
      );
    }
    return SkiaGlassPane(
      radius: radius,
      settings: settings,
      width: width,
      height: height,
      child: child,
    );
  }
}

/// 实心面：**零模糊、零离屏层**。现在只作为系统无障碍「高对比度」的保底
/// 材质（不再是用户可选的「纯色省电」档）。
///
/// 底色是**不透明**的：这一档的意义是不依赖背后内容，只保证文字可读。观感
/// 上它是一块干净的实色胶囊 —— 跟主题色板（[MeiloSkin.elevated] /
/// [MeiloSkin.card]）同源，只加 0.5dp 细描边和双层柔和浮起阴影，不再往内部
/// 叠一层 `FlatNavSurface` 的脏渐变与 1dp 白边。
class SolidNavSurface extends StatelessWidget {
  const SolidNavSurface({
    super.key,
    required this.radius,
    this.dark = false,
    this.width,
    this.height,
    required this.child,
  });

  final BorderRadius radius;
  final bool dark;
  final double? width;
  final double? height;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final Color fill = dark ? MeiloSkin.elevated(true) : MeiloSkin.card(false);
    final Color stroke = dark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.08);
    return SizedBox(
      width: width,
      height: height,
      child: RepaintBoundary(
        child: DecoratedBox(
          // 净色胶囊 + 双层投影：一层大范围柔光负责「浮起」，
          // 一层贴边接触影负责「有厚度」，两者都是普通 BoxShadow。
          decoration: BoxDecoration(
            color: fill,
            borderRadius: radius,
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.28 : 0.09),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.14 : 0.04),
                blurRadius: 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: DecoratedBox(
              // 0.5dp 描边画在内容之上（foreground）：真实的一根发丝线，
              // 不是压在子层底下、被底座与渐变盖住的那一条。
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: stroke, width: 0.5),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// 形变途中的扁平材质：**一层 srcOver 渐变**，禁掉任何非 srcOver 混合模式。
///
/// 折进来的三件事（对应静止态玻璃面 + 内描边 + 边高光，见 [navGlassFlat] 的注释）：
/// * 容器色（静止态由 `glassColor` 给）；
/// * 上沿提亮（原 luminosity + plus 的叠色，以及 plus 的边高光）；
/// * 下沿压暗（原 multiply 的内阴影 + screen 的底部提亮）。
///
/// 数值按「形变途中够用」取值，不追求与静止态逐像素相等 —— 要做到相等就得
/// 请回那几种混合模式，而那正是卡顿本身。
class FlatNavSurface extends StatelessWidget {
  const FlatNavSurface({super.key, required this.radius, this.dark = false});

  final BorderRadius radius;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    // 底色与渐变必须分两层画。BoxDecoration 里 gradient 一旦非空，color 会
    // 被整条忽略（Flutter 只在 gradient == null 时才画 color）—— 早先把两者
    // 写在同一个 decoration 上，「厚底子」从来没有被画出来，形变期这块面实际
    // 只剩一层薄纱：底下的页面直接透进胶囊里，读起来就是「先闪一帧白色透明」。
    //
    // 底色对齐 [MeiloSkin.card]：这是形变途中顶替玻璃 / 纯色面的那一帧，
    // 停在两端时它会立刻让位给真正的材质，但换主题 / 换材质档时不能跳色。
    final Color base = MeiloSkin.card(dark)
        .withValues(alpha: dark ? 0.90 : 0.94);
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          // 第一层：厚底子。形变期没有 blur 兜底，只能靠这层把背后的内容压住。
          DecoratedBox(
            decoration: BoxDecoration(color: base, borderRadius: radius),
          ),
          // 第二层：上沿提亮 → 下沿压暗的整条渐变（全是 srcOver，不进 saveLayer），
          // 边高光也画在这一层，压在底子之上。渐变刻意做轻：重渐变会在 320ms 的
          // 过渡里读成一块有脏污的塑料板。
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  Colors.white.withValues(alpha: dark ? 0.06 : 0.22),
                  (dark ? Colors.white : Colors.black).withValues(alpha: 0.01),
                  Colors.black.withValues(alpha: dark ? 0.10 : 0.03),
                ],
                stops: const <double>[0, 0.45, 1],
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: dark ? 0.12 : 0.55),
                width: 0.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
