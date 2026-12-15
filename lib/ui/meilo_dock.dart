import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;

import 'ios/app_icons.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../core/dock_compact.dart';
import '../core/dock_tint.dart';
import '../core/liquid_glass.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/meilo_accent.dart';
import '../core/nav_glass_shell.dart';
import '../core/motion.dart';
import '../core/skin_controller.dart';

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
    this.refraction,
    this.transparency,
    this.hideProgress = 0,
  });

  /// 当前选中的 Tab 序号（顺序必须与 [tabs] 一致）。
  final int index;

  final bool dark;

  /// 当前播放内容的封面主色。null = 冷启动还没封面，退回主题强调色。
  final Color? accent;

  final List<MeiloDockTab> tabs;
  final ValueChanged<int> onSelected;
  final VoidCallback onSearch;

  /// 「液态玻璃」开关的**历史参数**，现已不参与配方。
  ///
  /// 早先 `refract: false` 会把厚度与色散收平（那是磨砂 / 纯色三段控件
  /// 时代的遗留，Issue #7 已删掉那三段）。现在折射强度只有一个真源：
  /// 外观页那根「折射强度」滑块（`SkinScope.glassRefraction`），0% 就是
  /// 关掉折射。参数保留是为了不破坏外部调用点的签名，内部不再读它。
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

  /// 折射强度覆盖；null = 订阅 [SkinScope] 里的 `glassRefraction`
  /// （外观页 / 恢复备份会改它）。外观页预览可以显式传值。
  final double? refraction;

  /// 透明度覆盖；null = 订阅 [SkinScope] 里的 `glassTransparency`。
  final double? transparency;

  /// 父级 navHide 进度（0 = 常驻，1 = 完全隐藏）。
  ///
  /// 隐藏过渡中整条 Dock 被父级包在分数 [Opacity] 的 saveLayer 里，此时若仍走
  /// premium 会在离屏层里再抓一次全屏背景；过渡帧降为 standard 轻量档，静止
  /// （含完全隐藏）仍回 premium。
  final double hideProgress;

  @override
  Widget build(BuildContext context) {
    // 材质只有一种：液态玻璃。磨砂 / 纯色已随 Issue #7 移除，厚度与通透度
    // 由两个连续参数决定 —— 直接订阅 SkinScope，滑块一动这条底栏就跟着变。
    //
    // 旧的 `refract == false` 覆写已删除：它会把厚度 / 折射率 / 色散一起归零，
    // 与「折射强度」滑块抢同一个真值，导致滑块拖到 0% 再拖回来时底栏仍是
    // 平的。现在只认 `skin.glassRefraction`（0% 自然就是无折射）。
    final skin = SkinScope.maybeOf(context);
    final settings = navGlass(
      context,
      dark: dark,
      refraction: refraction ?? skin?.glassRefraction,
      transparency: transparency ?? skin?.glassTransparency,
    );

    // 封面色上玻璃前先做 HCT 校准：保色相，把彩度/亮度夹进干净区间。
    // 冷启动仍走原来的 Apple Music 绯红兜底。
    //
    // 选中胶囊自 2026-12-03 起是**半透白**（白 α 0.30 / 0.22），底色跟着主题
    // 走：浅色档透出来仍是亮白，深色档只是「深玻璃上提亮一档」，本质是深底。
    // 所以动态取色必须按当帧主题选档 —— 深色档给 `isDark: true` 的浅亮粉彩；
    // 若继续硬写 `isDark: false`，tone 38~50 的深色压在半透的深胶囊上会发闷
    // 发灰。未选中图标与文字照旧按 `dark` 走（深色浅白、浅色深墨）。
    final Color targetAccent = accent != null
        ? MeiloAccent.forGlass(accent!, isDark: dark)
        : (dark ? const Color(0xFFF2F2F7) : const Color(0xFF1C1C1E));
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
        // GlassTab 的静态规格（图标、标签、配色）只随这些值变化；_dockMorph
        // 每帧只改 progress，不应重建 tab 行对象。这里用值缓存，命中时直接复用
        // 上一帧的整个列表（Icon widget 也跟着复用）。
        final tabsKey = Object.hash(
          showLabels,
          dark,
          accentColor,
          ink,
          label,
          tracking,
          tabs.length,
        );
        final tabsSpec = _tabSpecsCache?.key == tabsKey
            ? _tabSpecsCache!.specs
            : _buildTabSpecs(tabs, tabsKey, showLabels, ink);

        return AnimatedBuilder(
          animation: morph,
          builder: (context, _) {
            final progress = morph.value.clamp(0.0, 1.0);
            final reduced = Motion.reduced(context);
            // navHide 中途的整条 Dock 在父级分数 Opacity(saveLayer) 里：premium
            // 会在离屏层内再抓一遍全屏背景（明显掉帧）。只在这段窗口降档，
            // 静止/落定仍走 premium 真玻璃。
            final GlassQuality effectiveQuality = navGlassQuality(
              progress,
            ) == GlassQuality.standard ||
                    (hideProgress > 0.001 && hideProgress < 0.999)
                ? GlassQuality.standard
                : GlassQuality.premium;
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
                  //
                  // 这里**不再**给 `GlassTabBar.minimizable` 传 `trailingButton`
                  // 的透明假按钮（原 `Opacity(0, Icon(search))`）：那颗药丸本身是
                  // 一整套完整的液态玻璃圆着色器，正好叠在右侧共享搜索圆的
                  // `_CompactGlassCircle` 正下方 —— 同一位置双份玻璃。改成用
                  // `tabWidth` 给四格条留出与原来完全一致的右侧落位（`总宽 −
                  // 搜索圆直径 − 缝`，与原 trailing 药丸预留的 `barHeight + gap`
                  // 逐像素相同），却少画一层玻璃。
                  _MorphFade(
                    opacity: dockBarFadeOpacity(progress),
                    child: Transform.scale(
                      key: const Key('dock-bar-morph-scale'),
                      alignment: Alignment.centerLeft,
                      scaleX: dockBarMorphScaleX(progress, reduced: reduced),
                      scaleY: 1.0,
                      child: IgnorePointer(
                        ignoring: progress > 0.45,
                        child: LayoutBuilder(
                          builder: (context, barConstraints) {
                            // 右侧留给共享搜索圆：直径 + 一道缝（与原库内
                            // trailing 药丸的 `targetH + spacing` 一致）。
                            final double reserved = searchDiameter + gap;
                            final double inner = math.max(
                              0.0,
                              barConstraints.maxWidth - reserved,
                            );
                            final double perTab = tabsSpec.isEmpty
                                ? inner
                                : inner / tabsSpec.length;
                            return GlassTabBar.minimizable(
                              tabs: tabsSpec,
                              selectedIndex: index,
                              onTabSelected: onSelected,
                              // 永不进入库的收起分支：收起态见下面自己的圆。
                              minimized: false,
                              onMinimizedTabTap: onExpand,
                              // 只占落位、不画玻璃：四格条按每格宽度收在左侧，
                              // 右侧那块由共享搜索圆接管（见上方注释）。
                              tabWidth: perTab,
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
                              // 选中胶囊是半透白（白 α 0.30 / 0.22，见
                              // `dockIndicatorColor`）：底色透出玻璃，图标与
                              // 文字仍吃封面的动态换色；只有 `selectedIconColor`
                              // / `selectedLabelStyle` 着色，块本身不吃 accent。
                              indicatorColor: dockIndicatorColor(dark),
                              // 整条底栏不再施加彩色交互光晕：那层色会把玻璃面
                              // 渲染成一块带色塑料，与「中性透镜」的口径冲突。
                              interactionGlowColor: null,
                              showIndicator: true,
                              quality: effectiveQuality,
                              settings: settings,
                              enableBlend: false,
                              groupBackdrop: true,
                              pressScale: 1.02,
                            );
                          },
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
                      quality: effectiveQuality,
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
                      quality: effectiveQuality,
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

/// 形变期的交叉淡出层：恒定挂 `Opacity`，只在参数上变化。
///
/// 过去在 `opacity >= 0.999` 时直接返回裸子树，展开/紧凑两端切换树形会把
/// GlassTabBar / 玻璃圆整棵卸载重挂。`RenderOpacity` 在 0 / 1 会自行短路绘制，
/// 因此画面一致、静止态零 saveLayer，同时子树全程保活。
class _MorphFade extends StatelessWidget {
  const _MorphFade({required this.opacity, required this.child});

  final double opacity;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // 恒定 Opacity 包装：端点归零/归一由 RenderOpacity 自己短路绘制，
    // 但子树永远留在树上，形变结束不再把底栏整棵卸载重挂。
    return Opacity(opacity: opacity.clamp(0.0, 1.0), child: child);
  }
}

typedef _TabSpecsCache = ({Object key, List<GlassTab> specs});

_TabSpecsCache? _tabSpecsCache;

List<GlassTab> _buildTabSpecs(
  List<MeiloDockTab> tabs,
  Object key,
  bool showLabels,
  Color ink,
) {
  final specs = <GlassTab>[
    for (final tab in tabs)
      GlassTab(
        icon: Icon(tab.icon),
        activeIcon: tab.activeIcon != null ? Icon(tab.activeIcon) : null,
        label: showLabels ? tab.label : '',
        glowColor: null,
      ),
  ];
  _tabSpecsCache = (key: key, specs: specs);
  return specs;
}

/// 一颗玻璃圆（紧凑态选中 Tab / 搜索）。常驻挂载。
///
/// 为什么不用库的收起分支：库在 `minimized` 翻转时会把整棵子树换成另一块
/// 玻璃，新面的首绘偶发一帧白。这里换成我们自己的圆 —— 与迷你条、底栏同
/// 一个 [navGlassShell]。左侧选中圆恒定 [kDockCompactDiameter]（只做透明度
/// 与绽放缩放）；右侧搜索圆按 [diameter] 从 60 收到 50（P1-5，展开与紧凑
/// 共用同一枚，不参与 bar 的 scaleX 形变）。
class _CompactGlassCircle extends StatefulWidget {
  const _CompactGlassCircle({
    super.key,
    required this.dark,
    required this.settings,
    required this.quality,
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
  State<_CompactGlassCircle> createState() => _CompactGlassCircleState();
}

class _CompactGlassCircleState extends State<_CompactGlassCircle> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value || !mounted) return;
    setState(() => _pressed = value);
  }

  void _handleTap() {
    if (widget.onTap == null) return;
    HapticFeedback.selectionClick();
    widget.onTap!();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    final pressScale = _pressed && !reduced ? 0.94 : 1.0;
    return Opacity(
      opacity: widget.visible.clamp(0.0, 1.0),
      child: Transform.scale(
        scale: widget.scale,
        child: IgnorePointer(
          ignoring: widget.visible < 0.5,
          child: Semantics(
            button: true,
            label: widget.semantic,
            child: GestureDetector(
              key: widget.buttonKey,
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => _setPressed(true),
              onTapUp: (_) => _setPressed(false),
              onTapCancel: () => _setPressed(false),
              onTap: _handleTap,
              child: AnimatedScale(
                scale: pressScale,
                duration: reduced
                    ? Duration.zero
                    : const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                child: navGlassShell(
                  dark: widget.dark,
                  settings: widget.settings,
                  radius: BorderRadius.circular(widget.diameter / 2),
                  width: widget.diameter,
                  height: widget.diameter,
                  quality: widget.quality,
                  press: _pressed ? 1.0 : 0.0,
                  child: Stack(
                    alignment: Alignment.center,
                    children: <Widget>[
                      Icon(widget.icon, size: MeiloSkin.dockIcon, color: widget.color),
                    ],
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
