/// 听书 · 液态玻璃 —— 只保留两类「库无关」的东西：
///
/// ① 色板 / 字体回退栈（`CozyPalette` / `CozyType`）—— 纯 token，不含任何绘制代码。
/// ② 玻璃配方常量 —— 库 `LiquidGlassSettings` 的实例，字段值对齐 GT Music
///    (`com.lumina.music.player`) 发现页底栏 / 迷你播放条的实际观感。
///
/// **本文件不含任何自绘玻璃组件。** 所有玻璃材质一律直接引用库的现成组件：
/// `GlassCard` / `GlassTabBar.bottom` / `GlassIconButton` / `GlassChip` /
/// `GlassSheet` / `GlassGroupedSection` / `GlassListTile` / `GlassSegmentedControl` /
/// `GlassSearchBar` / `GlassToast` / `GlassSwitch` / `GlassDivider`。
library;

import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'app_colors.dart';

/// ① 色板 —— 主色适配壁纸珊瑚玫红与温润白底
class CozyPalette {
  const CozyPalette._();

  static const Color background = Color(0xFF090A0F);
  static const Color surface = Color(0xFF13151D);
  static const Color surfaceVariant = Color(0xFF1C1F2B);
  static const Color surfaceContainer = Color(0xFF222634);
  static const Color surfaceContainerLow = Color(0xFF181B24);
  static const Color onBackground = Color(0xFFFFFFFF);
  static const Color onSurface = Color(0xFFFFFFFF);
  static const Color onSurfaceVariant = Color(0xFFB0B6C4);
  static const Color primary = Color(0xFFFF3B6B);
  static const Color primaryContainer = Color(0xFF3D1622);
  static const Color onPrimaryContainer = Color(0xFFFFB3C4);
  static const Color secondary = Color(0xFF0A84FF);
  static const Color secondaryContainer = Color(0xFF152A4A);
  static const Color tertiary = Color(0xFF30D158);
  static const Color tertiaryContainer = Color(0xFF143820);
  static const Color outline = Color(0xFF5E6475);
  static const Color outlineVariant = Color(0xFF2E3240);
  static const Color error = AppColors.danger;
  static const Color errorContainer = Color(0xFF4A1818);
  static const Color success = Color(0xFF16A34A);
}

/// ② 排版回退栈
class CozyType {
  const CozyType._();

  static const List<String> fallbackFamilies = <String>[
    'PingFang SC',
    'Noto Sans SC',
    'MiSans',
    'HarmonyOS Sans',
    'sans-serif',
  ];
}

/// ③ 底栏 / 迷你播放条配方 —— 库 iOS 27 基线 + 四件光学成分全开（三版演进见下）
///
/// 【第一版：直接套 ios27 预设（已废）】
/// 库的 `LiquidGlassSettings.ios27Light` / `ios27Dark` 是照 iOS 26 原生
/// TabBar 逐像素标定的，它们的 `glassColor` 本身就是 `Color(0x87F8F8F8)`
/// —— **53% 不透明白**，再加 `frost: 14` 霜化。两者叠加后，渲染出来是一块
/// 奶白磨砂板：背后封面的明暗结构被抹平成接近均匀的浅灰，观感是「不透明的
/// 玻璃壳」，而不是透明。
///
/// 【GT Music 怎么做的（同一套库，同一个 `GlassTabBar`）】
/// 把它的 APK 拆开看：`assets/flutter_assets/packages/liquid_glass_widgets/
/// shaders/` 五个 shader 都在，`libapp.so` 里有 `liquid_glass_widgets`(67) /
/// `GlassTabBar`(4) / `GlassQuality`(2) / `LiquidRoundedSuperellipse`(1)，
/// 但 **`ios26` / `ios27` 一次都没有** —— 它压根没引用任何 Apple 预设，
/// 走的是库的默认材质：`glassColor` 全透明、`blur` 5、`frost` 0、
/// `thickness` 20、`rimShade` 0。
///
/// 实测它的底栏像素（y 1740 一行，2× 放大目视 + 网格采样）：玻璃内部仍然
/// 能看出背后封面的明暗起伏（同列像素在 170~200 之间摆动，玻璃外的页面底色
/// 是 215~223），也就是说 —— **模糊是在的，但填充极淡**，所以「透」看得出来。
///
/// 【第二版：库默认材质（已废，见文末第三版）】
/// 上一版在默认材质上又叠了 `glassColor: 0x22FFFFFF`(13% 白雾)、
/// `thickness: 22`、`blur: 18`、`saturation: 1.4`、`edgeAbsorption: 0.05`、
/// `rimShade: 0.3 / rimLight: 0.6`、`glowIntensity: 0.4`、`shadowElevation: 0.9`。
/// 实测（`shots/iterations/home_now.png`，x=540 竖切）：
/// - 玻璃内部 **比页面底色更暗更灰**：栏内 165/202/227，栏上页面 178/212/239
///   —— 一块「压暗的平板」，玻璃该有的「透出背后结构」完全不存在；
/// - 13% 白雾在浅蓝底上根本看不出提亮，却在暗色内容上糊成奶味；
/// - `rimShade`/`rimLight` 想撑出的边界，在浅底上只剩下方一小圈**外扩白光**
///   （实测栏外 +8 luma 的光晕带），看图像「底部发光」而不是「一条玻璃栏」。
/// 这些字段库默认值都是 0 / 关闭 —— 于是本版**全部归零**。方向已在 2026-11-05 推翻：
/// 全零等于把折射带、边高光、色散一起关死，只剩模糊，见文末第三版。
///
/// 【「透」靠的不是材质，是背后真的有东西】
/// 逐像素扫描过整条栏：栏内整条 180px 高的带子里**没有任何内容**（三页的
/// 列表都在末尾留了 84+78+36dp 的空白避让，见 `lib/ui/common.dart:
/// calculateBottomInset`），玻璃背后是接近纯色的渐变 → 无论什么材质都只能
/// 渲染成一块「有色平板」。GT 的底栏是压在封面上的（见上文实测像素）。
/// 所以内容必须能滑到栏下面去；材质本身则要回到 iOS 27 基线再打开四件光学成分
/// （只留默认材质就等于只剩模糊，见下条）。
///
/// 【第三版（现行，2026-11-05）：回到 iOS 27 基线 + 四件光学成分全开】
/// 「奶白」的根不是预设全错，而是 `frostOpacity` 0.73/0.85 把折射结果整片罩白，
/// 同时 lightIntensity / fresnelStrength / chromaticAberration 又被显式置 0 —— 于是
/// 只剩 tint + 高斯 blur，读作「一块微透明的膜」。现行做法：保留预设的 frost 云与
/// rimShade，frostOpacity 压到 0.60/0.72、thickness 32→44、n 1.24→1.40、
/// paraxial→spherical（真 Snell，边缘偏差更陡），再开 lightIntensity 0.22/0.20、
/// fresnel 0.22/0.18、chromatic 0.02；浅色给双层 `BoxShadow`、深色给 `shadowElevation: 8`。
/// 逐项数值与理由见常量块上方的注释；第一/二版的逐像素数据留在
/// `docs/history/glass_dock_fix.md` 与 `shots/iterations/w*.png`。

/// ⑤ 滑槽配方（播放页进度条 / 音量条）。
///
/// 直接搬库里的 `LiquidGlassSettings.ios27Dark`（对标 iOS 27
/// `glassEffect(.regular)` 的暗色实测配方），只把 `thickness` 从 32 收到 16：
/// 32 的视差折射带在 18dp 高的槽上会横跨整条，把槽心抬成一条亮带；16 ≈ 槽高
/// 的 0.89，paraxial 透镜带刚好铺满槽体而不溢出。
///
/// **必须配 `GlassQuality.premium` 调用**（见 play.dart 的 GlassContainer）。
/// 库文档明写：standard 路径只近似出 blur（顶 frost）与高光（顶 rimLight），
/// 而 `rimShade` 描边、`bodyShade` 凹面、paraxial 透镜带都是 premium-only。
/// 之前一直用默认 standard，所以无论怎么调白雾比例，槽体都只是一块死灰。
///
/// 播放页恒定暗场（模糊封面 + 三层黑 scrim），背景亮度只有 16-17，玻璃没有
/// 明亮内容可折射；但 premium 的描边/凹面/边缘光都是自发光自阴影层，不吃
/// 背景亮度 —— 这正是纯黑上唯一能"看出是玻璃"的部分。
const LiquidGlassSettings kGlassTrackDark = LiquidGlassSettings(
  glassColor: Color(0x1FFFFFFF),
  saturation: 1.4,
  blur: 0.6,
  blurWeight: 2.5,
  frost: 14,
  frostOpacity: 0.85,
  frostClamp: -0.45,
  frostWeight: 0.5,
  thickness: 16,
  refractiveIndex: 1.24,
  lensModel: GlassLensModel.paraxial,
  lightAngle: -1.5707963267948966,
  lightIntensity: 0,
  fresnelStrength: 0,
  chromaticAberration: 0,
  edgeAbsorption: 0.035,
  rimShade: 1,
  rimShadeEnds: 0,
  rimLight: 1.15,
  bodyShade: 0.28,
  shadowElevation: 0,
);

/// 【液态玻璃总开关（外观页「液态玻璃」→ `set.hiTrans`）】
///
/// 掌的是**播放页滑槽**（[trackGlass]）这一层：开 = 真玻璃配方，关 = 退到
/// 实心雾面，不做折射、不模糊，省掉 shader 与整屏拷贝，老机器/省电模式用。
///
/// 底栏 / 迷你条**不再受它影响**：取消磨砂与纯色之后，那两块永远走
/// [navGlass] 的液态玻璃，厚度与通透度只由 [kGlassRefraction] /
/// [kGlassTransparency] 决定。老用户以前点过「经典极简纯色」把这一项关掉，
/// 也不该在升级后得到一块没有玻璃的底栏。
///
/// 由 `lib/main.dart` 用 `AppState.hiTransGlass` 覆写（外观页写回它），
/// 所以**这个值在运行期会变**，取值必须现读、不能缓存到 const 里。
bool kGlassHiTrans = true;

/// 液态玻璃的两个连续可调参数（外观页「折射强度 / 透明度」）。
///
/// 取代了原来的三档材质（液态玻璃 / 轻磨砂 / 纯色省电）：磨砂与纯色不再是
/// 独立材质，而是这套参数的两个端点 ——
/// - 折射拉到 0 = 没有透镜与色散（等价于过去的「轻磨砂」或更轻）；
/// - 透明度拉到 0 = 雾面最厚实（接近过去的「纯色」观感）。
///
/// 两个都是运行期可变量（外观页 / 恢复备份会改它们），材质层同步读取，
/// 不能缓存进 const。
const double kDefaultGlassRefraction = 0.60;
const double kDefaultGlassTransparency = 0.40;

/// 折射强度 `0.0 ~ 1.0`：越大折射越强，0 为无折射 / 无色散。
double kGlassRefraction = kDefaultGlassRefraction;

/// 透明度 `0.0 ~ 1.0`：越大越清透、越小越厚实。
double kGlassTransparency = kDefaultGlassTransparency;

const LiquidGlassSettings _kSolidLight = LiquidGlassSettings(
  // 中性纯白半透：不再带暖米纸色（0xE6F7F4F1），换主题时纯色面不会偏黄。
  glassColor: Color(0xE6FFFFFF),
  thickness: 0,
  blur: 0,
  frost: 0,
  refractiveIndex: 1.0,
  saturation: 1.0,
  glowIntensity: 0,
  whitenStrength: 0,
  edgeAbsorption: 0,
  rimShade: 0,
  rimLight: 0,
  bodyShade: 0,
  shadowElevation: 0.3,
);

const LiquidGlassSettings _kSolidDark = LiquidGlassSettings(
  // 中性卡片黑：对齐 MeiloSkin 的 dark card #1C1C1E，不再用蓝黑 #0E1016。
  glassColor: Color(0xE61C1C1E),
  thickness: 0,
  blur: 0,
  frost: 0,
  refractiveIndex: 1.0,
  saturation: 1.0,
  glowIntensity: 0,
  whitenStrength: 0,
  edgeAbsorption: 0,
  rimShade: 0,
  rimLight: 0,
  bodyShade: 0,
  shadowElevation: 0.3,
);

/// 实心降级配方（液态玻璃关掉 / 系统「降低透明度」）。
///
/// 源码在 `GlassSurface.kt:642-644` 走的是 `emptyBackdrop() + drawRect(containerColor α=1)`，
/// 即纯实心、无内外阴影 —— 这里同样一个玻璃字段都不留，只给一层厚底色托住文字。
LiquidGlassSettings solidGlass(BuildContext context, {bool? dark}) {
  final isDark = dark ?? (Theme.of(context).brightness == Brightness.dark);
  return isDark ? _kSolidDark : _kSolidLight;
}

/// 底栏 / 迷你条 / 搜索圆钮的材质入口：以 [kNavGlassLight] / [kNavGlassDark]
/// 为基线，按 [refraction]（折射强度）与 [transparency]（透明度）两个连续
/// 参数现算一份 [LiquidGlassSettings]。
///
/// 系统无障碍「高对比度」下仍返回实心配方 [solidGlass] 保底 —— 那是一种
/// 不以观感为优先的系统偏好，「更透的玻璃」只会让文字更难读。
///
/// 历史坑（保留在这里，别再走回去）：2026-10 之前颜色是**手绘**的四层叠出来的
/// —— `GlassFillLayer` 的 luminosity 叠色 + 内阴影 multiply/screen + 边高光 plus
/// + 外包投影。那四层每帧重开 saveLayer、形变期 27–36ms/帧，而且一旦把 tint
/// 直接交给玻璃就会「白上叠白」变成奶白板。叠色层已随材质一起删掉，体身色现在
/// 只由 `glassColor` + `frost` 云承担（bodyMode 用库默认 adaptive）。
LiquidGlassSettings navGlass(
  BuildContext context, {
  bool? dark,
  double? refraction,
  double? transparency,
}) {
  final isDark = dark ?? (Theme.of(context).brightness == Brightness.dark);
  // 系统「降低透明度 / 高对比度」时是实心配方，没有玻璃面可叠，别动它。
  if (MediaQuery.maybeOf(context)?.highContrast ?? false) {
    return solidGlass(context, dark: dark);
  }
  final double r = (refraction ?? kGlassRefraction).clamp(0.0, 1.0).toDouble();
  final double t = (transparency ?? kGlassTransparency)
      .clamp(0.0, 1.0)
      .toDouble();

  // ── 折射：厚度、折射率、菲涅尔/边高光、色散全部线性跟随 r ─────────────
  //
  // r = 0 时 thickness 也归零：库的透镜带宽度就是 thickness，清零等于把
  // 折射与色散整条管线关掉（`navGlassPress` 会为它保留按压的亮度反馈）。
  // 低折射（< 5%）跳过 RGB 三通道采样：那点色散肉眼看不见，却要多采两次背景。
  final double thickness = 54.0 * r;
  final double refractiveIndex = 1.0 + 0.52 * r;
  final double chromaticAberration = r < 0.05 ? 0.0 : 0.018 * r;
  final double fresnelStrength = isDark
      ? lerpDouble(0.05, 0.24, r)!
      : lerpDouble(0.06, 0.28, r)!;
  final double lightIntensity = isDark
      ? lerpDouble(0.05, 0.25, r)!
      : lerpDouble(0.06, 0.28, r)!;
  final double edgeAbsorption = 0.08 * r;

  final base = isDark ? kNavGlassDark : kNavGlassLight;

  // ── 透明度：必须同时动 frostOpacity + glassColor.a（+ 深色 bodyShade）──
  //
  // bodyMode 是库默认的 `GlassBodyMode.adaptive`：它只认 glassColor 的 α 与
  // frost 云。只改 frostOpacity 会被容器底色盖住、只改 glassColor.a 又会被
  // 霜化云盖住 —— 三者一起走，肉眼才看得出「从厚实到清透」的连续变化。
  final double frostOpacity = isDark
      ? lerpDouble(0.94, 0.18, t)!
      : lerpDouble(0.90, 0.15, t)!;
  final double glassAlpha = isDark
      ? lerpDouble(0.42, 0.06, t)!
      : lerpDouble(0.80, 0.12, t)!;
  final double bodyShade = isDark ? lerpDouble(0.44, 0.10, t)! : base.bodyShade;

  return base.copyWith(
    glassColor: Colors.white.withValues(alpha: glassAlpha),
    frostOpacity: frostOpacity,
    bodyShade: bodyShade,
    thickness: thickness,
    refractiveIndex: refractiveIndex,
    chromaticAberration: chromaticAberration,
    fresnelStrength: fresnelStrength,
    lightIntensity: lightIntensity,
    edgeAbsorption: edgeAbsorption,
  );
}

/// 导航玻璃配方的来历。
///
/// 历史来源：`D:/kaifa/壁纸/app/lib/core/liquid_glass.dart:534-571`，即
/// `CozyGlassDock` 交给 `GlassTabBar.bottom` 的那套参数（用户原话：「他都有，
/// 而且他的液态玻璃效果更好」）。1.13 时代的容器色 0x2EFFFFFF、thickness 26、
/// n 1.48、ambientRim 调法都已作废，别再按那套改。
///
/// 「厚 / 白」的观感由两个独立旋钮管（2026-11-04 退回库组件后的定案）：
///
/// 1. **面内白度 = 容器底色 α + `frost` 云**。1.16 起雾面主体归 `frost` 一组，
///    底色 α 只负责色调与那层托底。试过绕开它（自采样 shader 拧 α、叠白纱），
///    实测那条路的体色是亮度保持的（applyGlassColorLW），α 只改色调不改白度 ——
///    观感不对，已整体退回库的 `GlassContainer`，
///    见 lib/core/skia_glass.dart 的 `skiaGlassNeedsSampling`。
/// 2. **边缘弯折带 = thickness**。只改折射取样点的位移量与宽度
///    （lightweight_glass.frag:420 edgeOffset = normal × edgeInfluence ×
///    thickness × 0.5），收小它，边上那圈「厚玻璃棱」就变窄变淡。
///
/// bodyMode 用库默认 adaptive：clear 是自采样那套的配套值，组件路径下 adaptive
/// 才有那层 ambientDarken 压底，面内不会发灰。
// ─────────── 基线：库的 iOS 27 预设（liquid_glass_widgets 1.16.1） ───────────
//
// 库原文：liquid_glass_widgets-1.16.1/lib/src/engine/liquid_glass_settings.dart:243-291
// （ios27Light / ios27Dark，对着原生 glassEffect(.regular) 逐项量出来的）。
// 老配方（blur 10 / thickness 26 / n 1.48 / ambientRim 0.32）没传 1.16 新增的
// frost 一组字段，全落默认 0 —— 只剩 tint + 高斯 blur，白底上一张半透明白膜。
//
// 容器色只做中性化微调：
//   浅色 —— 沿用预设同一 α（0x78 ≈ 47%），色相收成中性纯白（不再是暖米
//           #F7F4F1：暖色容器压在蓝/绿主题的纸面上会透出一层脏黄）；
//   深色 —— 原样保留预设的 12% 白薄膜。换成品黑 #0E1016 会反转 adaptive
//           的亮度模型（那支是按「在深底上抬一点亮度」标的），观感会变浑。
// ─────────── 2026-11-05：四件光学成分全开（YG 定稿方向） ───────────
//
// 上一版直接照搬 ios27 预设，那是苹果 glassEffect(.regular) 的「磨砂」档：
// lightIntensity / fresnelStrength / chromaticAberration 全 0，thickness 32 +
// paraxial 又是最窄最缓的一档，frostOpacity 0.73/0.85 再把折射副本罩白 ——
// 观感只剩「模糊 + 透明」，看不出是一块玻璃。
//
// 这一版把另外三件打开（磨砂保留，只把 frostOpacity 降到 0.60/0.72 让棱带透出来）：
//   ② 边缘折射带  thickness 32→44、n 1.24→1.40、paraxial→spherical
//   ③ 边高光/菲涅尔 lightIntensity 0→0.22/0.20、fresnelStrength 0→0.22/0.18、
//                    rimLight 1/1.15→1.6/1.7、edgeAbsorption 0.035→0.06
//   ④ 色散         chromaticAberration 0→0.02
//   ④ 投影         浅色换双层阴影（0x14/18/(0,8) + 0x0A/4/(0,2)）、深色 shadowElevation 0→8
//
// 实测基线：雷电 gt2（Android 14 / 1440x2560@640 / Impeller Vulkan）同机同帧对比。
const Color kNavGlassLightTint = Color(0x78FFFFFF);
const Color kNavGlassDarkTint = Color(0x1FFFFFFF);

const LiquidGlassSettings kNavGlassLight = LiquidGlassSettings(
  glassColor: kNavGlassLightTint,
  saturation: 2.1,
  blur: 0.0,
  blurWeight: 0.8,
  frost: 14,
  frostOpacity: 0.64,
  frostClamp: 0.4,
  frostWeight: 2.0,
  // ② 边缘折射带：Apple iOS 26 .regular 光学标定 —— 更薄的 34dp 棱带 + 1.32
  //    折射率与 spherical Snell，折射收束成安静的一圈而不是厚棱镜。
  thickness: 34,
  refractiveIndex: 1.32,
  lensModel: GlassLensModel.spherical,
  lightAngle: 1.5707963267948966, // pi / 2：光从上方来
  // ③ 边高光 / 菲涅尔：掠射角轻抬 + 一圈柔亮棱，丝滑不刺眼。
  lightIntensity: 0.18,
  fresnelStrength: 0.18,
  // ④ 色散：极轻微的边缘彩边，几乎不可见。
  chromaticAberration: 0.008,
  edgeAbsorption: 0.05,
  rimShade: 1,
  rimLight: 1.45,
  // ④ 投影：双层（大范围柔和 + 贴边接触影），让整块浮起来。
  shadow: <BoxShadow>[
    BoxShadow(color: Color(0x14000000), blurRadius: 18, offset: Offset(0, 8)),
    BoxShadow(color: Color(0x0A000000), blurRadius: 4, offset: Offset(0, 2)),
  ],
);

const LiquidGlassSettings kNavGlassDark = LiquidGlassSettings(
  glassColor: kNavGlassDarkTint,
  saturation: 1.4,
  blur: 0.0,
  blurWeight: 2.5,
  frost: 14,
  frostOpacity: 0.74,
  frostClamp: -0.45,
  frostWeight: 0.5,
  thickness: 34,
  refractiveIndex: 1.32,
  lensModel: GlassLensModel.spherical,
  lightAngle: -1.5707963267948966, // -pi / 2：光从下方来
  lightIntensity: 0.16,
  fresnelStrength: 0.15,
  chromaticAberration: 0.008,
  edgeAbsorption: 0.05,
  rimShade: 1,
  rimShadeEnds: 0,
  rimLight: 1.55,
  bodyShade: 0.28,
  shadowElevation: 8,
);

/// 按住底栏时的光学增幅 —— **不新增任何一层玻璃**，就地抬这一块玻璃自己的参数。
///
/// ## 为什么不是「手指底下浮一枚透镜」
///
/// 1.13 的 `GlassContainer` 文件头（`glass_container.dart:77-107`）把「玻璃套玻璃」
/// 直接列为反模式：容器会给整棵子树设 `InheritedLiquidGlass.avoidsRefraction`，
/// 而 `useOwnLayer: true` 在 Impeller 上会再开一个 `BackdropFilterLayer` ——
/// `liquid_glass_render_object.dart:78-99` 里父层把 child 画在 backdrop pass
/// **之外**，于是子层采到的是「页面 + 已经画好的父玻璃」，二次采样。
///
/// 2. 本仓没有给任何玻璃传过 `backgroundKey`（全 `lib/` 零命中），嵌套进去的那层
///    采不到背景：轻量档 sampler 0 是 1×1 透明 dummy
///    （`lightweight_liquid_glass.dart:848-853`），`lightweight_glass.frag:390` 的
///    亮度闸门判 `testLuma < 0.02` 走 PATH B —— 只剩 frost + rim + fresnel，画
///    出来是一块 8–12% 的乳白平色。所以按住不叠新层。
///
/// ## 按住改了什么
///
/// 只就地抬这一块玻璃自己的参数，最稳的一条是**玻璃增密**：`glassColor.a` 抬
/// [kNavGlassPressOpacity]（浅 10% → 22% / 深 12% → 24%），[Motion.fast] 推满、
/// [Motion.slow] 退回；Impeller 上再抬 thickness / 折射率 / 上沿高光 / 体色压暗
/// （[navGlassPress] 的 copyWith 那几项，轻量档不读，等于白抬，所以增密排第一）。
///
/// 数值刻意轻 —— 底栏是常年挂着的控件，按一下整条跳到另一档会像加载态。
LiquidGlassSettings navGlassPress(LiquidGlassSettings base, double press) {
  final p = press.clamp(0.0, 1.0);
  if (p <= 0) return base;
  final alpha = (base.glassColor.a + kNavGlassPressOpacity * p)
      .clamp(0.0, 1.0)
      .toDouble();
  // 折射拉到 0%（thickness 归零）时没有折射带可以通电 —— 但仍要留一点
  // 玻璃亮度反馈：整块面按进度提亮，看起来是「按住了」而不是「没反应」。
  if (base.thickness <= 0) {
    return base.copyWith(glassColor: base.glassColor.withValues(alpha: alpha));
  }
  return base.copyWith(
    // 最稳的一条：整块面按进度变厚（轻量档里唯一看得见的就是它）。
    glassColor: base.glassColor.withValues(alpha: alpha),
    // 以下只有 Impeller 会读：3D 斜面、边缘折射、上沿高光、体色压暗。
    thickness: base.thickness + _kPressThickness * p,
    refractiveIndex: base.refractiveIndex + _kPressRefraction * p,
    lightIntensity: base.lightIntensity + 0.35 * p,
    rimLight: base.rimLight + 0.45 * p,
    rimShade: base.rimShade + 0.10 * p,
    bodyShade: base.bodyShade + 0.12 * p,
  );
}

/// 按住时玻璃本体增密多少（alpha）。
///
/// 0.12 是「一眼看得出、又没换一块板」的位置：64% → 76%。再往上加，底栏就不再
/// 是玻璃而是一块磨砂塑料，按下去像被选中而不是被压住。
const double kNavGlassPressOpacity = 0.12;

/// 按下时玻璃加厚多少（dp）与折射率抬高多少（只有 Impeller 认）。
const double _kPressThickness = 6;
const double _kPressRefraction = 0.05;

/// 滑槽的「省电」版本：与 _kSolidDark 同口径 —— 不折射、不模糊、无发丝边，
/// 只留一层半透明白把槽形托出来。
const LiquidGlassSettings _kSolidTrack = LiquidGlassSettings(
  glassColor: Color(0x2BFFFFFF),
  thickness: 0,
  blur: 0,
  frost: 0,
  refractiveIndex: 1.0,
  saturation: 1.0,
  glowIntensity: 0,
  whitenStrength: 0,
  edgeAbsorption: 0,
  rimShade: 0,
  rimLight: 0,
  bodyShade: 0,
  shadowElevation: 0,
);

/// 播放页进度条 / 音量条的滑槽材质。
///
/// 播放页恒定是暗场（模糊封面 + 三层黑 scrim），没有浅色场合，所以只有一支
/// 深色配方，不走 `glassCardSettings` 那套明暗分支。
LiquidGlassSettings trackGlass() {
  return kGlassHiTrans ? kGlassTrackDark : _kSolidTrack;
}
