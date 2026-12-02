import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;

import 'ios/app_icons.dart';

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../core/dock_compact.dart';
import '../core/dock_tint.dart';
import '../core/liquid_glass.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/meilo_accent.dart';
import '../core/nav_glass_shell.dart';
import '../core/motion.dart';

/// 底栏的一格。
@immutable
class MeiloDockTab {
  const MeiloDockTab({
    required this.icon,
    this.activeIcon,
    required this.label,
  });

  final IconData icon;
  final IconData? activeIcon;
  final String label;
}

/// 连续液态形变（Apple iOS 26 liquid morph）：展开态四格条与紧凑圆
/// **重叠交叉淡入淡出**，全程玻璃在场量不为零，避免中点「闪一下白」。
///
/// 展开态的四格条在 `p ∈ [0.12, 0.68]` 平滑退场，紧凑圆在 `p ∈ [0.32, 0.82]`
/// 平滑登场；两者在 `[0.32, 0.68]` 同时在场，中点 `p=0.5` 的可见度之和
/// 始终 ≥ 0.6。`minimized` 恒为 false、两态常驻挂载，静止态只有一层绘制。
double dockBarFadeOpacity(double progress) {
  final p = progress.clamp(0.0, 1.0);
  if (p <= 0.12) return 1.0;
  if (p >= 0.68) return 0.0;
  final t = (p - 0.12) / (0.68 - 0.12);
  return (1.0 - Curves.easeInOutCubic.transform(t)).clamp(0.0, 1.0);
}

/// 紧凑圆在进度 `p` 下的可见度（0 = 不画，1 = 全显）。
///
/// 与 [dockBarFadeOpacity] 在 `[0.32, 0.68]` 重叠，保证玻璃连续性。
double dockCompactCircleOpacity(double progress) {
  final p = progress.clamp(0.0, 1.0);
  if (p <= 0.32) return 0.0;
  if (p >= 0.82) return 1.0;
  final t = (p - 0.32) / (0.82 - 0.32);
  return Curves.easeOutCubic.transform(t).clamp(0.0, 1.0);
}

/// 展开态四格条的水平收缩：1.0 → 0.64（向左对齐，朝紧凑圆收拢）。
///
/// 减弱动态效果时恒为 1.0，不做形变。
double dockBarMorphScaleX(double progress, {bool reduced = false}) {
  if (reduced) return 1.0;
  final p = progress.clamp(0.0, 1.0);
  return 1.0 - 0.36 * Curves.easeInOutCubic.transform(p);
}

/// 紧凑圆的绽放：0.84 → 1.0，从收缩的条体中分离出来时平滑放大。
///
/// 减弱动态效果时恒为 1.0；`p == 1` 时精确为 1.0，保证 50dp 尺寸不变。
double dockCompactCircleScale(double progress, {bool reduced = false}) {
  if (reduced) return 1.0;
  final p = progress.clamp(0.0, 1.0);
  final t = ((p - 0.25) / 0.75).clamp(0.0, 1.0);
  return 0.84 + 0.16 * Curves.easeOutCubic.transform(t);
}

/// 底部悬浮控制台 —— 库 [GlassTabBar.minimizable] 的薄壳。
///
/// 2026-11-05 起不再自绘：上一版是自己画玻璃面 + 实心指示块 + 手写 tween
/// 滑动，动效与库差三层（弹簧/初速继承、指示器 thickness 撑开、果冻剪切），
/// 用户明确要库的那套，于是整条换成组件本身。
///
/// 材质仍由 [navGlass] + [kNavGlassLight] / [kNavGlassDark] 给（2026-11-05 起的
/// 四件光学成分全开档：雾面 + 折射带 + 边高光/菲涅尔 + 色散与投影），
/// 组件只负责几何、指示器与动效：
///
/// 1. 指示块位置 = 真弹簧 + 手指初速继承（VelocitySpringBuilder，
///    落位 snappy 350ms / bounce 0.15，拖拽中 interactive 150ms / 0.14）；
/// 2. 指示器是折射透镜 + 行进期 thickness 0→1 撑开，实心底块按比例淡出；
/// 3. 条体果冻形变 + barSway 跟随。
///
/// ## 两态形变（普通 ↔ 紧凑）
///
/// 库的 minimized 是布尔、不是 0→1 的进度，且由假变真时会把整棵子树换成另一块
/// 玻璃（新面首绘偶发一帧白）—— 所以这里**恒传 `minimized: false`**，不接库的
/// 收起分支；紧凑态改画自己的 [navGlassShell] 圆。左侧选中圆按 [morph] 淡入淡出；
/// 右侧搜索圆**展开与紧凑共用同一枚**（钉在 `right: 0`，不参与 bar 的 scaleX
/// 形变，只按进度收直径 60 → 50，见 P1-5），否则过渡里会同时出现两个搜索圆。
/// 宿主管的只有几何：迷你条滑位、整簇 124 → 60、合并态 2dp 居中（见 Shell）。
class MeiloDock extends StatelessWidget {
  const MeiloDock({
    super.key,
    required this.index,
    required this.dark,
    required this.tabs,
    required this.onSelected,
    required this.onSearch,
    this.accent,
    this.refract = true,
    this.fixed = false,
    this.tracking = MeiloType.defaultTracking,
    this.height = MeiloSkin.dockHeight,
    this.radius = MeiloSkin.radiusDock,
    this.gap = MeiloSkin.gapTight,
    this.morph = const AlwaysStoppedAnimation<double>(0),
    this.onExpand,
    this.showLabels = true,
    this.material,
  });

  /// 当前选中的 Tab 序号（顺序必须与 [tabs] 一致）。
  final int index;

  final bool dark;

  /// 当前播放内容的封面主色。null = 冷启动还没封面，退回主题强调色。
  final Color? accent;

  final List<MeiloDockTab> tabs;
  final ValueChanged<int> onSelected;
  final VoidCallback onSearch;

  /// 「液态玻璃」开关：关掉只把厚度与色散收平，模糊与雾面照旧。
  final bool refract;

  /// 贴底长条模式（左右与底部不再留白，由父级控制）。
  final bool fixed;

  final double tracking;
  final double height;
  final double radius;

  /// 底栏与搜索圆钮之间的缝。
  final double gap;

  /// 紧凑度 0..1 的唯一进度源：0 = 满宽四格，1 = 收成一枚圆。
  final ValueListenable<double> morph;

  /// 紧凑态下点那颗圆 → 变回普通态。
  final VoidCallback? onExpand;

  /// 四格是否显示文字标签（外观页「底栏显示文字」）。默认 true = 既有观感。
  final bool showLabels;

  /// 材质档；null = 现读 [kNavBarMaterial]（外观页 / 恢复备份会改它）。
  ///
  /// [NavBarMaterial.liquid] 走库的 `GlassTabBar`（真折射玻璃）；
  /// [NavBarMaterial.frosted] / [NavBarMaterial.solid] 换成自绘的
  /// [_LightweightDockBar]，不进折射 shader，见 `lib/core/nav_glass_shell.dart`。
  final NavBarMaterial? material;

  @override
  Widget build(BuildContext context) {
    // 材质档：显式传入优先，否则现读全局量（外观页 / 恢复备份会改它）。
    final NavBarMaterial mode = material ?? kNavBarMaterial;
    // 总开关关着时 liquid 这一档实际画的是纯色面（见 [navGlassShell]）。
    // 展开态必须先按同一条口径换算，否则会在这里继续挂库的 [GlassTabBar]
    // —— 一条**真折射**的玻璃栏，而紧凑圆和迷你条已经是纯色，三块面各画各的。
    final NavBarMaterial barMaterial = mode == NavBarMaterial.liquid && !kGlassHiTrans
        ? NavBarMaterial.solid
        : mode;
    final bool glassTabBar = mode == NavBarMaterial.liquid && kGlassHiTrans;
    final base = navGlass(context, dark: dark);
    final settings = refract
        ? base
        : base.copyWith(
            thickness: 0,
            refractiveIndex: 1.0,
            chromaticAberration: 0,
          );

    // 封面色上玻璃前先做 HCT 校准：保色相，把彩度/亮度夹进干净区间。
    // 冷启动仍走原来的 Apple Music 绯红兜底。
    final Color targetAccent = accent != null
        ? MeiloAccent.forGlass(accent!, isDark: dark)
        : MeiloSkin.musicBrandAccent(
            context,
            override: MeiloSkin.accent(context, null),
          );
    final ink = MeiloSkin.text(dark);
    final label = MeiloType.style(
      size: MeiloSkin.dockLabel,
      lineHeight: MeiloSkin.dockLabel * 1.3,
      weight: FontWeight.w600,
      tracking: tracking,
    );

    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: targetAccent),
      duration: Motion.reduced(context)
          ? Duration.zero
          : const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      builder: (context, animatedAccent, child) {
        final accentColor = animatedAccent ?? targetAccent;
        final tabsSpec = <GlassTab>[
          for (final tab in tabs)
            GlassTab(
              icon: Icon(tab.icon),
              activeIcon: tab.activeIcon != null ? Icon(tab.activeIcon) : null,
              // 关掉标签就交空串给库：库的 label 字号由
              // `selectedLabelStyle` / `unselectedLabelStyle` 覆盖（那是本文件
              // 传进去的 10sp 排版），所以单改 `labelFontSize` 是无效的，
              // 真正能让文字消失的只有这一处。
              label: showLabels ? tab.label : '',
              // 选中态只染图标与文字：格子后面不再铺一层彩色光晕，
              // 否则整块选中格看起来都变成了封面色。
              glowColor: null,
            ),
        ];

        return AnimatedBuilder(
          animation: morph,
          builder: (context, _) {
            final progress = morph.value.clamp(0.0, 1.0);
            final reduced = Motion.reduced(context);
            // 这一帧的底栏高度：展开 60（= [MeiloSkin.dockHeight]）→ 合并 50
            // （与迷你条、两颗紧凑圆同高）。
            final double dockHeight = lerpDouble(
              height,
              kDockCompactDiameter,
              progress,
            )!;
            // P1-5：右侧搜索圆的直径走**同一条**插值（展开 60 → 紧凑 50，
            // 与导航栏等高 → 与迷你条等高），行高只有一个来源。
            // 关键是它不再参与下面那层 `Transform.scale(scaleX: …)`：搜索圆全程
            // 钉在 right: 0，只缩直径，不横向压扁、也不左移 —— 所以过渡里不会出现
            // 「大圆被压扁 + 小圆淡入」两枚同时可见的搜索圆。
            final double searchDiameter = dockHeight;
            // 两态**同时常驻**，只做透明度交叉：
            //  · 展开态用库的 minimizable，但始终 `minimized: false` —— 库一旦由
            //    假变真会把整棵子树换成另一块玻璃（内部 `if (isSearchActive)` 那条），
            //    新玻璃首绘那一帧就是用户说的「一帧白」。
            //  · 紧凑态自己画：左侧选中圆恒 50、只淡入淡出（缩到底那一帧一行三件同高）；
            //    右侧搜索圆不淡入淡出，它是展开态那颗本身，只跟着 [searchDiameter] 收。
            // 两端 opacity 是 0 / 1：Flutter 在 0 时直接跳过绘制，静止态只有一棵
            // 玻璃面在跑；只有过渡那 200~300ms 两边同时在场。
            return SizedBox(
              // 行高跟着形变从 60 收到 50（= 迷你条高）：2026-11-23 YG 的口径是
              // 「合并也变成 50，就是导航栏缩小成和播放条一样高的」。这里高度只有
              // 一个来源（本 SizedBox + 库的 barHeight），库内部不再自己收高，
              // 两条几何不会打架（2026-11-17 那帧白就是这么来的）。
              height: dockHeight,
              child: Stack(
                children: <Widget>[
                  // 展开态四格条：重叠交叉淡出 + 水平收缩，朝左侧紧凑圆液态收拢。
                  Opacity(
                    opacity: dockBarFadeOpacity(progress),
                    child: Transform.scale(
                      key: const Key('dock-bar-morph-scale'),
                      alignment: Alignment.centerLeft,
                      scaleX: dockBarMorphScaleX(progress, reduced: reduced),
                      scaleY: 1.0,
                      child: IgnorePointer(
                        ignoring: progress > 0.45,
                        child: glassTabBar
                            ? GlassTabBar.minimizable(
                                tabs: tabsSpec,
                                selectedIndex: index,
                                onTabSelected: onSelected,
                                // 永不进入库的收起分支：收起态见下面自己的圆。
                                minimized: false,
                                onMinimizedTabTap: onExpand,
                                trailingButton: GlassTabBarTrailingButton(
                                  // P1-5：库这颗尾随药丸现在只干两件事——给四格条
                                  // 占住右侧的落位，以及把 `Icons.search_rounded`
                                  // 留在 GlassTabBar 里（test/dock_component_test.dart
                                  // 的「点搜索圆交回宿主」按图标找它，并断言点一下
                                  // 会交回宿主）。但它是**库内部**画的，位置在整个
                                  // IgnorePointer 子树里，必然跟着上面那层
                                  // Transform.scale 一起被横向压扁、左移。
                                  // 用户真正看见的那一枚是本文件右侧的共享搜索圆
                                  // （固定在 right: 0），所以把库这颗的字形藏掉：
                                  // 否则形变途中会有两个搜索图标一起左移。
                                  icon: Opacity(
                                    opacity: 0,
                                    child: Icon(AppIcons.search),
                                  ),
                                  onTap: onSearch,
                                  label: '搜索',
                                ),
                                barHeight: dockHeight,
                                minimizedBarHeight: kDockCompactDiameter,
                                barBorderRadius: radius,
                                // 外距（dockSide / dockBottom）与行高都由 Shell 给，组件内不再留。
                                horizontalPadding: 0,
                                verticalPadding: 0,
                                spacing: gap,
                                tabPadding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                iconLabelSpacing: 4,
                                iconSize: MeiloSkin.dockIcon,
                                labelFontSize: showLabels
                                    ? MeiloSkin.dockLabel
                                    : 0,
                                selectedLabelStyle: label.copyWith(
                                  color: accentColor,
                                ),
                                unselectedLabelStyle: label.copyWith(
                                  color: ink.withValues(alpha: 0.72),
                                ),
                                selectedIconColor: accentColor,
                                unselectedIconColor: ink.withValues(
                                  alpha: 0.72,
                                ),
                                // 指示块是 MeiloX 的「中性 10% 块」，不是库默认的强调色块：
                                // 图标与文字吃 accent，块本身保持中性（深色白 10% / 浅色黑 10%）。
                                // 只有 `selectedIconColor` / `selectedLabelStyle` 着强调色，
                                // 选中的是图标与文字，不是整块指示器。
                                indicatorColor: dockIndicatorColor(dark),
                                // 整条底栏不再施加彩色交互光晕：那层色会把玻璃面
                                // 渲染成一块带色塑料，与「中性透镜」的口径冲突。
                                interactionGlowColor: null,
                                showIndicator: true,
                                quality: navGlassQuality(progress),
                                settings: settings,
                                enableBlend: false,
                                groupBackdrop: true,
                                pressScale: 1.02,
                              )
                            // 轻磨砂 / 纯色省电：**不挂库的折射组件**
                            // （GlassTabBar 的每个格子都会带一层玻璃面 +
                            // shader），换成一颗自制四格条，材质从同一个
                            // [navGlassShell] 出 —— 那两条快路径已经在壳里
                            // 按 [mode] 切到 FrostedNavSurface / SolidNavSurface。
                            : _LightweightDockBar(
                                tabs: tabs,
                                index: index,
                                onSelected: onSelected,
                                dark: dark,
                                height: dockHeight,
                                gap: gap,
                                accentColor: accentColor,
                                ink: ink,
                                labelStyle: label,
                                showLabels: showLabels,
                                settings: settings,
                                quality: navGlassQuality(progress),
                                material: barMaterial,
                              ),
                      ),
                    ),
                  ),
                  // 紧凑圆：选中 Tab（常驻挂载）。
                  Positioned(
                    left: 0,
                    // 居中在当帧行高里：p=0 时行高 60、圆 50，顶到 5；落定后行高
                    // 也是 50，两者重合，正好与迷你条同高。
                    top: (dockHeight - kDockCompactDiameter) / 2,
                    width: kDockCompactDiameter,
                    height: kDockCompactDiameter,
                    child: _CompactGlassCircle(
                      key: const Key('dock-compact-tab'),
                      dark: dark,
                      settings: settings,
                      quality: navGlassQuality(progress),
                      material: barMaterial,
                      icon: tabs[index].activeIcon ?? tabs[index].icon,
                      // 紧凑圆同样只染图标：玻璃面本身保持中性，
                      // 不再叠一层封面色径向洗光（那块色让选中态变成「彩色圆」）。
                      color: accentColor,
                      semantic: tabs[index].label,
                      onTap: onExpand,
                      visible: dockCompactCircleOpacity(progress),
                      scale: dockCompactCircleScale(progress, reduced: reduced),
                    ),
                  ),
                  // 搜索圆（P1-5）：展开态与紧凑态**共用这一枚**，钉死在 right: 0，
                  // 而且不在上面那层 Transform.scale 里 —— 形变途中它只按
                  // [searchDiameter] 收直径（60 → 50），既不横向压扁也不左移，
                  // 所以过渡里始终只有一枚可见的搜索圆。
                  Positioned(
                    right: 0,
                    top: (dockHeight - searchDiameter) / 2,
                    width: searchDiameter,
                    height: searchDiameter,
                    child: _CompactGlassCircle(
                      key: const Key('dock-compact-search'),
                      // 既有测试按这个 key 找「轻量档的搜索圆」；轻量档自己的圆已经
                      // 撤掉了（那也是被压扁的那一颗），搜索圆全场只剩这一枚，
                      // 于是 key 落在共享圆的点按层上。
                      buttonKey: const Key('dock-lightweight-search'),
                      dark: dark,
                      settings: settings,
                      quality: navGlassQuality(progress),
                      material: barMaterial,
                      diameter: searchDiameter,
                      icon: AppIcons.search,
                      color: ink.withValues(alpha: 0.72),
                      semantic: '搜索',
                      onTap: onSearch,
                      // 它就是展开态那颗搜索圆，全程在场：不再淡入淡出，
                      // 也不做绽放缩放（直径已经由 searchDiameter 承担形变）。
                      visible: 1.0,
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// 一颗玻璃圆（紧凑态选中 Tab / 搜索）。常驻挂载。
///
/// 为什么不用库的收起分支：库在 `minimized` 翻转时会把整棵子树换成另一块
/// 玻璃，新面的首绘偶发一帧白。这里换成我们自己的圆 —— 与迷你条、底栏同
/// 一个 [navGlassShell]。左侧选中圆恒定 [kDockCompactDiameter]（只做透明度
/// 与绽放缩放）；右侧搜索圆按 [diameter] 从 60 收到 50（P1-5，展开与紧凑
/// 共用同一枚，不参与 bar 的 scaleX 形变）。
class _CompactGlassCircle extends StatelessWidget {
  const _CompactGlassCircle({
    super.key,
    required this.dark,
    required this.settings,
    required this.quality,
    required this.material,
    required this.icon,
    required this.color,
    required this.semantic,
    this.onTap,
    required this.visible,
    this.scale = 1.0,
    this.diameter = kDockCompactDiameter,
    this.buttonKey,
  });

  final bool dark;
  final LiquidGlassSettings settings;
  final GlassQuality quality;

  /// 这一颗圆要画的材质档（由 [MeiloDock] 换算后传进来，见那里的
  /// `barMaterial`）：紧凑圆与展开条必须同一档，否则形变途中两块面会跳色。
  final NavBarMaterial material;

  final IconData icon;
  final Color color;
  final String semantic;
  final VoidCallback? onTap;

  /// 0 = 展开态（不画）、1 = 紧凑态。0 时 Opacity 让 Flutter 直接跳过绘制。
  final double visible;

  /// 液态形变期从 0.84 绽放至 1.0；`p == 1` 时精确 1.0，保持 50dp 布局尺寸。
  /// Transform.scale 不改变 layout size，因此 getSize 恒为 50。
  final double scale;

  /// 这一颗圆的直径（dp）。默认 [kDockCompactDiameter]（紧凑态固定 50）；
  /// 共享搜索圆在形变途中由 60 平滑收到 50，所以玻璃面、圆角与布局尺寸
  /// 全部跟着这个值走（[Transform.scale] 不改布局，做不到这一点）。
  final double diameter;

  /// 点按层（GestureDetector）上的 key。共享搜索圆要保留既有测试用的
  /// `dock-lightweight-search`，又不能和左侧那颗圆撞 key，所以只给搜索圆传。
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: visible.clamp(0.0, 1.0),
      child: Transform.scale(
        scale: scale,
        child: IgnorePointer(
          ignoring: visible < 0.5,
          child: Semantics(
            button: true,
            label: semantic,
            child: GestureDetector(
              key: buttonKey,
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: navGlassShell(
                dark: dark,
                material: material,
                settings: settings,
                radius: BorderRadius.circular(diameter / 2),
                width: diameter,
                height: diameter,
                quality: quality,
                child: Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    Icon(icon, size: MeiloSkin.dockIcon, color: color),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 轻量四格条（[NavBarMaterial.frosted] / [NavBarMaterial.solid]）。
///
/// 为什么不复用库的 `GlassTabBar`：那条组件每一格都自带玻璃面与 shader 参数，
/// 在「轻磨砂 / 纯色省电」这两档里全都用不上 —— 省电档连一点模糊都不该有。
/// 这里换成 `Stack` + [AnimatedAlign]：一个**全胶囊**中性指示块在格子之间平滑
/// 滑动（不再是每格一块圆角 16 的方底硬切），几何、配色、交互与库那条逐项对齐
/// （4 格等分、强调色只落图标/文字、非选中 72% 墨色、右侧给搜索圆让出同样的宽）。
///
/// 材质本身不在这里画：外壳交给 [navGlassShell]，它按传进来的 [material] 落到
/// [FrostedNavSurface] / [SolidNavSurface]（见 `core/nav_glass_shell.dart`），
/// 所以这条组件在两条低开销路径上共用同一份几何。
class _LightweightDockBar extends StatelessWidget {
  const _LightweightDockBar({
    required this.tabs,
    required this.index,
    required this.onSelected,
    required this.dark,
    required this.height,
    required this.gap,
    required this.accentColor,
    required this.ink,
    required this.labelStyle,
    required this.showLabels,
    required this.settings,
    required this.quality,
    required this.material,
  });

  final List<MeiloDockTab> tabs;
  final int index;
  final ValueChanged<int> onSelected;
  final bool dark;

  /// 当帧行高（展开 60，形变途中收到 50）。
  final double height;

  /// 四格条与搜索圆之间的缝（[MeiloSkin.gapTight]）。
  final double gap;

  final Color accentColor;

  /// 正文墨色（深色白 / 浅色黑）：未选中图标与文字用它的 72%。
  final Color ink;

  final TextStyle labelStyle;
  final bool showLabels;
  final LiquidGlassSettings settings;
  final GlassQuality quality;

  /// 这一条要画的材质档（frosted / solid，或总开关关掉后换算出来的 solid）。
  final NavBarMaterial material;

  @override
  Widget build(BuildContext context) {
    final BorderRadius pill = BorderRadius.circular(height / 2);
    // 搜索圆直径跟当帧行高：展开态 60（与导航胶囊同高），形变落定后 50
    // （= 紧凑圆 / 迷你条）。这一档不再自己画那颗圆（P1-5：它长在 Transform
    // 里，会被压扁并左移），只按同一个直径把宽度让出来 —— 见下方 Row 尾部。
    final double searchDiameter = height
        .clamp(kDockCompactDiameter, MeiloSkin.dockHeight)
        .toDouble();
    final Duration slide = Motion.reduced(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
    // 图标与库那条同一档（28）× 0.92：给 10sp 标签留出行高，形变到 50 高时
    // 也不会把文字挤出胶囊（展开时库那条同样按行高等比让位）。
    final double iconSize = MeiloSkin.dockIcon * 0.92;
    // 字号只夹到 1.2：底栏是固定行高的控件，系统字号再大也只能牺牲一点，
    // 否则文字会把图标挤出胶囊（这一档没有库的自适应排版兜底）。
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: navGlassShell(
                dark: dark,
                material: material,
                settings: settings,
                radius: pill,
                height: height,
                quality: quality,
                child: Padding(
                  // 与库那条一致：格子外沿留 4，行内上下各让一点，指示块不贴边。
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 3,
                  ),
                  child: LayoutBuilder(
                    builder: (BuildContext context, BoxConstraints c) {
                      final int count = tabs.length;
                      final double slot = count <= 0
                          ? c.maxWidth
                          : c.maxWidth / count;
                      // 指示块整块平移：-1（最左）… 1（最右），与格子等宽等分。
                      final double x = count <= 1
                          ? 0
                          : -1 + 2 * index.clamp(0, count - 1) / (count - 1);
                      return Stack(
                        children: <Widget>[
                          // 一个**全胶囊**中性指示块（圆角 = 高/2），由
                          // [AnimatedAlign] 从一格滑到另一格；以前是每格各画一块
                          // 圆角 16 的方底硬切，切换时像换了一张卡片而不是选中移动。
                          Positioned.fill(
                            child: AnimatedAlign(
                              duration: slide,
                              curve: Curves.easeOutCubic,
                              alignment: Alignment(x, 0),
                              child: SizedBox(
                                width: slot,
                                height: c.maxHeight,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    // 中性透镜：块本身不吃强调色，
                                    // 强调色只落在选中格的图标与文字上。
                                    color: dockIndicatorColor(dark),
                                    borderRadius: BorderRadius.circular(
                                      (height - 6) / 2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Row(
                            children: <Widget>[
                              for (var i = 0; i < count; i++)
                                _cell(i, iconSize),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
            SizedBox(width: gap),
            // 右侧不再自己画搜索圆（P1-5）：这一整条都在 `Transform.scale` 里，
            // 自己画就一定会被横向压扁、右沿左移，和上面那枚永不形变的共享圆
            // 撞成「两个搜索圆」。这里只把它的位置按同样的直径 + 缝让出来，
            // 否则第四格会滑到共享圆底下。可见的那一枚在 [MeiloDock] 的 Stack 里。
            SizedBox(width: searchDiameter),
          ],
        ),
      ),
    );
  }

  Widget _cell(int i, double iconSize) {
    final tab = tabs[i];
    final selected = i == index;
    final color = selected ? accentColor : ink.withValues(alpha: 0.72);
    final icon = selected ? (tab.activeIcon ?? tab.icon) : tab.icon;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: tab.label,
        child: GestureDetector(
          key: Key('dock-lightweight-tab-$i'),
          behavior: HitTestBehavior.opaque,
          onTap: () => onSelected(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            // 指示块已提到父级 Stack（整块滑动），这里只画内容：
            // 选中态 = 强调色图标 + 强调色文字。
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: iconSize, color: color),
                if (showLabels) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    tab.label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    style: labelStyle.copyWith(color: color),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
