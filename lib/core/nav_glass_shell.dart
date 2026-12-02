import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'liquid_glass.dart';
import 'meilo_skin.dart';
import 'skia_glass.dart';

/// 底栏与迷你播放条共用的导航玻璃壳。
///
/// 三个出口按 [kNavBarMaterial] 分岔（外观页「导航栏材质」，见 [NavBarMaterial]）：
/// * [NavBarMaterial.liquid] —— 下面的 [_NavGlassSurface]：库的 `GlassContainer`
///   （或 Skia 自采样面），折射 + 边高光 + 色散全开，视觉最通透、代价最高；
/// * [NavBarMaterial.frosted] —— [FrostedNavSurface]：一次 σ22 模糊 + 半透明雾面，
///   没有 shader、没有背景纹理采样；
/// * [NavBarMaterial.solid]（以及 `kGlassHiTrans == false`，即「不要玻璃」）——
///   [SolidNavSurface]：跟随主题色板的实色胶囊 + 0.5dp 描边，零模糊、零离屏层。
///
/// 底栏和迷你条本来是同一种材质，但各写一遍就会漂：m21498 用户把两条摆在
/// 一起比，说迷你条「不像底部那条玻璃」。现在两块都走这里，材质只有一个
/// 来源：调用方传进来的 [LiquidGlassSettings]（见 `liquid_glass.dart` 的
/// kNavGlassLight / kNavGlassDark：库 iOS 27 预设，再开四件光学成分）。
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
  required LiquidGlassSettings settings,
  required BorderRadius radius,
  required Widget child,
  double? width,
  double? height,
  GlassQuality quality = GlassQuality.premium,
  bool flat = false,
  double press = 0,
  NavBarMaterial? material,
}) {
  // 材质档：显式传入优先，否则现读全局量。
  //
  // 为什么必须能传：全局 [kNavBarMaterial] 只有一个，而同一个页面里可能同时
  // 挂着两种材质（比如外观页的预览块）。更关键的是「液态玻璃总开关」关掉时
  // 全局量仍是 liquid，只有调用方（[MeiloDock]）知道此刻该画成 solid；
  // 光看全局量会让展开态继续走库的 GlassTabBar，与紧凑圆/迷你条的纯色面对不上。
  final effective = material ?? kNavBarMaterial;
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
  // ── 低开销快路径（外观页「导航栏材质」，见 [NavBarMaterial]）────────────
  //
  // 这几支完全不进 `GlassContainer` / `SkiaGlassPane`：没有折射 shader、
  // 没有背景纹理采样，`solid` 连模糊都没有。
  //
  // 顺序有讲究：
  // 1. `frosted` 先判 —— 它是用户明示的材质档，本来就不吃折射管线，所以
  //    `kGlassHiTrans`（液态玻璃总开关，只管折射与色散）不该把它降级成纯色；
  // 2. `solid`，以及**液态玻璃总开关关掉**（`!kGlassHiTrans`）—— 后者等于
  //    「不要玻璃」，那就一条离屏层都不留，直接给纯色面；
  // 3. `liquid` + 高透开着 —— 原样交给下面的 [_NavGlassSurface]。
  if (effective == NavBarMaterial.frosted) {
    return FrostedNavSurface(
      radius: radius,
      dark: dark,
      width: width,
      height: height,
      child: child,
    );
  }
  if (effective == NavBarMaterial.solid || !kGlassHiTrans) {
    return SolidNavSurface(
      radius: radius,
      dark: dark,
      width: width,
      height: height,
      child: child,
    );
  }

  // 按住时的「通电」就地发生在这块玻璃上：抬它自己的厚度 / 折射 / 高光 /
  // 体色，**不往里面塞第二块玻璃**（嵌套会把子层画到父层的 backdrop pass
  // 之外，见 pressLens 那段注释）。
  //
  // 形变期（flat）不接 press：那一支是纯 srcOver 渐变，没有光学可抬，硬改
  // settings 也不会有任何像素变化。
  return _NavGlassSurface(
    dark: dark,
    settings: navGlassPress(settings, press),
    radius: radius,
    width: width,
    height: height,
    quality: quality,
    child: child,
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

/// 轻磨砂面（`NavBarMaterial.frosted`）：**一层 BackdropFilter 模糊** 顶替整块
/// 折射玻璃。
///
/// 与 [_NavGlassSurface] 的差别只有材质，不含任何 shader：
/// * 没有折射（不需要 thickness / 折射率 / 背景纹理采样）；
/// * 没有全屏采样（`SkiaGlassPane` 那条路整条跳过）；
/// * 只有一次 σ22 的高斯模糊 + 一层跟随主题的半透明雾面 + 顶部高光渐层 +
///   0.5dp 内高光边 + 一圈柔和外投影 —— 对齐 Apple `systemChromeMaterial`
///   的「轻磨砂」观感：背后的色块仍然透得出来，只是被糊成柔和的色团。
///
/// 底色不再写死 74%–80% 的死白 / 蓝灰遮罩（`0xCCFAF9F7` / `0xBD1B1D24`）：
/// 那层不透明色把模糊结果整片罩住，三档材质看起来只剩一块灰板。现在取
/// [MeiloSkin.card] 的 60%–68%，主题换色时磨砂面跟着一起变。
///
/// 公开类型（不是私有）：测试要 `find.byType(FrostedNavSurface)` 确认这一档
/// 真的没走 `GlassContainer`。
class FrostedNavSurface extends StatelessWidget {
  const FrostedNavSurface({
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

  /// 雾面模糊的半径。22 是 Apple `systemChromeMaterial` 那一档：
  /// 背后的封面 / 色块被糊成柔光，但明暗结构还在，看得出是磨砂而不是实心。
  static const double blurSigma = 22;

  @override
  Widget build(BuildContext context) {
    final Color base = MeiloSkin.card(dark).withValues(
      alpha: dark ? 0.60 : 0.68,
    );
    // 顶部高光：浅色抬 22% 白，深色只抬 8%，让面有一个「光从上面来」的方向。
    final Color topSheen = Colors.white.withValues(alpha: dark ? 0.08 : 0.22);
    // 内高光边：浅色几乎是一道白线，深色只是一圈很淡的提亮。
    final Color innerEdge = dark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.75);
    return SizedBox(
      width: width,
      height: height,
      child: RepaintBoundary(
        child: DecoratedBox(
          // 投影画在裁剪之外的那一层：与真玻璃同一档「浮起来」的观感，但只有
          // 普通 BoxShadow（不模糊背景、不开离屏层）。双层 = 大范围柔光 +
          // 贴边接触影。
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.30 : 0.10),
                blurRadius: 22,
                offset: const Offset(0, 10),
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.16 : 0.05),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
              child: DecoratedBox(
                // 第一层：跟随主题的半透明雾面（BoxDecoration 里 gradient 非空时
                // color 会被忽略，所以底色与高光必须分成两层画）。
                decoration: BoxDecoration(
                  color: base,
                  borderRadius: radius,
                ),
                child: DecoratedBox(
                  // 第二层：极轻的顶部高光渐层。
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[topSheen, topSheen.withValues(alpha: 0)],
                      stops: const <double>[0, 0.55],
                    ),
                  ),
                  child: DecoratedBox(
                    // 第三层（foreground）：0.5dp 内高光边，压在内容之上才不会被
                    // 子层盖掉。
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      border: Border.all(color: innerEdge, width: 0.5),
                    ),
                    child: child,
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

/// 纯色省电面（`NavBarMaterial.solid`）：**零模糊、零离屏层**。
///
/// 底色是**不透明**的：这一档的意义是不依赖背后内容，老机型 / 省电模式下
/// 连一次 backdrop 采样都不做。观感上它是一块干净的实色胶囊 —— 跟主题色板
/// （[MeiloSkin.elevated] / [MeiloSkin.card]）同源，只加 0.5dp 细描边和
/// 双层柔和浮起阴影，不再往内部叠一层 `FlatNavSurface` 的脏渐变与 1dp 白边。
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
    final Color base = MeiloSkin.card(dark).withValues(
      alpha: dark ? 0.90 : 0.94,
    );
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
