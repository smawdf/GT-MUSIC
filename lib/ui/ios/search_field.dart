/// iOS 搜索框：胶囊底 + 前置放大镜 + 有字才出现的清空键。
///
/// 取代 lib/ui/surface.dart 里那个 SurfaceSearchField（那一版是「不透明纸面」
/// 时期的产物，底色走 SurfaceTone，字重也不跟全局字间距）。行为一致：
/// 受控 controller、可选 focusNode、autofocus、回车走 search。
library;

import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Alignment, BorderRadius, Colors, Curves;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassBackdropGroup, GlassQuality;

import '../../core/meilo_skin.dart';
import '../../core/meilo_type.dart';
import '../../core/motion.dart';
import '../../core/nav_glass_shell.dart';
import '../../core/skin_controller.dart';
import 'app_icons.dart';
import 'kit.dart';
import 'nav.dart' show IosGlassPillButton;

class IosSearchField extends StatefulWidget {
  const IosSearchField({
    super.key,
    required this.controller,
    this.focusNode,
    this.placeholder = '搜索',
    this.height = 44,
    this.autofocus = false,
    this.textStyle,
    this.placeholderStyle,
    this.iconColor,
    this.clearSemanticLabel = '清空',
    this.dark,
    this.onSubmitted,
    this.onCancel,
    this.showCancel = false,
    this.glass = false,
    this.glassQuality = GlassQuality.premium,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String placeholder;

  /// AM 的搜索框是 44dp 高（不是 48）：和分段控件、行高是同一套栅格。
  final double height;

  final bool autofocus;
  final TextStyle? textStyle;
  final TextStyle? placeholderStyle;
  final Color? iconColor;
  final String clearSemanticLabel;
  final bool? dark;
  final ValueChanged<String>? onSubmitted;

  /// 搜索页聚焦/有字时挂在胶囊右侧的「取消」。为空时其它调用方零变化。
  final VoidCallback? onCancel;
  final bool showCancel;

  /// iOS 26 液态玻璃浮层胶囊：交给 [navGlassShell] 出真折射/高光材质，
  /// 而非原来的纯色 segmentTrack。默认 false，老调用方观感不变。
  final bool glass;

  /// 玻璃材质档位；默认 premium，与 MiniPlayerCapsule / MeiloDock 一致。
  final GlassQuality glassQuality;

  @override
  State<IosSearchField> createState() => _IosSearchFieldState();
}

class _IosSearchFieldState extends State<IosSearchField>
    with SingleTickerProviderStateMixin {
  /// 调用方没给 focusNode 时用这一份；有给时它始终保持 disposed，不进焦点树。
  FocusNode? _fallback;

  FocusNode get _effectiveFocus =>
      widget.focusNode ?? (_fallback ??= FocusNode());

  bool get _cancelVisible => widget.showCancel && widget.onCancel != null;

  late final AnimationController _cancelCtl = AnimationController(
    vsync: this,
    duration: Motion.fast,
    value: _cancelVisible ? 1.0 : 0.0,
  );

  void _syncCancel({required bool reduced}) {
    final target = _cancelVisible ? 1.0 : 0.0;
    if (reduced) {
      _cancelCtl.stop();
      _cancelCtl.value = target;
      return;
    }
    if ((_cancelCtl.value - target).abs() < 0.001) return;
    if (target > 0.5) {
      _cancelCtl.forward();
    } else {
      _cancelCtl.reverse();
    }
  }

  @override
  void initState() {
    super.initState();
    _effectiveFocus.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant IosSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      // 真正切走的只有调用方的旧节点：内部 fallback 会原样复用，不能摘监听器。
      if (oldWidget.focusNode != null) {
        oldWidget.focusNode!.removeListener(_onFocusChanged);
      }
      // 调用方换成自己的节点后，内部那份不再需要：先确保它没监听器再关，
      // 免得 dispose 时的 unfocus 通知打到已摘掉的回调上。
      if (oldWidget.focusNode == null && widget.focusNode != null) {
        _fallback?.removeListener(_onFocusChanged);
        _fallback?.dispose();
        _fallback = null;
      }
      // 若新的有效节点不是复用的 fallback（即调用方刚传入了节点），挂上监听器。
      if (widget.focusNode != null) {
        widget.focusNode!.addListener(_onFocusChanged);
      }
    }
    if (widget.onCancel == null) {
      _cancelCtl.stop();
      _cancelCtl.value = 0.0;
    } else if (oldWidget.showCancel != widget.showCancel ||
        oldWidget.onCancel == null) {
      _syncCancel(reduced: Motion.reduced(context));
    }
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _cancelCtl.dispose();
    (_fallback ?? widget.focusNode)?.removeListener(_onFocusChanged);
    // 只关自己建的那份；调用方传进来的节点归它自己（搜索页的 _focusNode
    // 会一直活到页面 dispose，这里提前关掉会让宿主后续 focus 失效）。
    _fallback?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.dark ?? iosIsDark(context);
    final tracking = iosTracking(context);
    final muted = widget.iconColor ?? MeiloSkin.faint(isDark);
    final base = widget.textStyle ?? MeiloType.body(tracking);
    final reduced = Motion.reduced(context);
    final cancelVisible = widget.showCancel && widget.onCancel != null;
    final focus = _effectiveFocus;
    final focused = focus.hasFocus;
    // 光标与「取消」跟着品牌强调色走：浅/深模式以及用户在外观页选的皮肤色
    // 都要和 Apple Music 那套一致，不能一个走墨色一个走绯红。
    final brandAccent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    // 占位样式只覆盖「颜色」这一个维度（P1-14）：
    // 以前是 `placeholderStyle ?? base.copyWith(淡色)` —— 调用方一旦传了自己的
    // 占位样式，字号/字重/字距就整份丢掉，占位文字会和输入文字不是同一套排版；
    // 反过来没传时又要保证淡色统一走 MeiloSkin.faint（深/浅模式同一个口径）。
    // 所以在「调用方给的整体样式」上只替换颜色，没给就退回本控件的基准样式。
    final placeholderTextStyle = (widget.placeholderStyle ?? base).copyWith(
      color: widget.placeholderStyle?.color ??
          (isDark
              ? Colors.white.withValues(alpha: 0.56)
              : Colors.black.withValues(alpha: 0.52)),
    );

    // 发丝描边：纯中性色，聚焦只做极轻的光学提亮，绝不染品牌色。
    final borderColor = isDark
        ? Colors.white.withValues(alpha: focused ? 0.20 : 0.10)
        : Colors.black.withValues(alpha: focused ? 0.12 : 0.06);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          // 搜索胶囊内容：放大镜 + 输入框 + 有字才出现的清空键。
          // 玻璃分支交给 navGlassShell 画材质，这一行只负责布局，不叠自绘底色。
          child: SizedBox(
            height: widget.height,
            child: Builder(
              builder: (context) {
                final skin = SkinScope.maybeOf(context);
                final capsule = Row(
                  children: <Widget>[
                    const SizedBox(width: 14),
                    // 纯单色放大镜：零底框、零聚焦染色，只有光标保留品牌色。
                    Icon(AppIcons.searchCupertino, size: 18, color: muted),
                    const SizedBox(width: 8),
                    Expanded(
                      child: CupertinoTextField(
                        controller: widget.controller,
                        focusNode: focus,
                        autofocus: widget.autofocus,
                        padding: EdgeInsets.zero,
                        decoration: null,
                        cursorColor: brandAccent,
                        style: base.copyWith(color: MeiloSkin.text(isDark)),
                        placeholder: widget.placeholder,
                        placeholderStyle: placeholderTextStyle,
                        textInputAction: TextInputAction.search,
                        onSubmitted: widget.onSubmitted,
                      ),
                    ),
                    // 有字才出现的清空键，和 iOS 搜索框同一套节奏。
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: widget.controller,
                      builder: (context, value, _) {
                        if (value.text.isEmpty) {
                          return const SizedBox(width: 14);
                        }
                        return Semantics(
                          label: widget.clearSemanticLabel,
                          button: true,
                          // P2-13：清除键的热区撑到整行高（= 胶囊 height），
                          // Center 放在 GestureDetector 里面，命中区才是整行。
                          child: SizedBox(
                            height: widget.height,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: widget.controller.clear,
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Icon(
                                    AppIcons.clearCircled,
                                    size: 17,
                                    color: muted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                );

                if (widget.glass) {
                  // iOS 26 Liquid Glass：与底栏 / 迷你条同一枚 navGlassShell，
                  // 光泽跟随皮肤折射/透明度；默认 premium，静止态与
                  // MiniPlayerCapsule / MeiloDock 使用同一套光学参数。
                  return navGlassShell(
                    dark: isDark,
                    refraction: skin?.glassRefraction,
                    transparency: skin?.glassTransparency,
                    radius: BorderRadius.circular(widget.height / 2),
                    height: widget.height,
                    quality: widget.glassQuality,
                    press: focused ? 0.15 : 0.0,
                    child: capsule,
                  );
                }

                return AnimatedContainer(
                  duration: reduced ? Duration.zero : Motion.fast,
                  curve: Curves.easeOut,
                  decoration: BoxDecoration(
                    color: focused
                        ? (isDark
                            ? Colors.white.withValues(alpha: 0.12)
                            : Colors.white.withValues(alpha: 0.72))
                        : MeiloSkin.segmentTrack(isDark),
                    borderRadius: BorderRadius.circular(widget.height / 2),
                    border: Border.all(color: borderColor, width: 0.5),
                    boxShadow: focused
                        ? <BoxShadow>[
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.22 : 0.06,
                              ),
                              blurRadius: 12,
                              offset: const Offset(0, 2),
                            ),
                          ]
                        : const <BoxShadow>[],
                  ),
                  child: capsule,
                );
              },
            ),
          ),
        ),
        // Apple Music 的「取消」从胶囊右侧展开：宽度与透明度由同一控制器同步收放，
        // 隐藏过程中保留文字完整淡出收拢，彻底隐藏后再卸载节点，不留空洞跳帧。
        AnimatedBuilder(
          animation: _cancelCtl,
          builder: (context, _) {
            final t = Curves.easeOut.transform(_cancelCtl.value.clamp(0.0, 1.0));
            if (!cancelVisible && t <= 0.001) {
              return const SizedBox.shrink();
            }
            return IgnorePointer(
              ignoring: !cancelVisible,
              child: ClipRect(
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: t,
                  child: Opacity(
                    opacity: t,
                    child: Semantics(
                      label: '取消搜索',
                      button: true,
                      // P2-13 同上：「取消」原来只有文字那一行高（~17dp），
                      // 撑到整行高后竖向好点得多；文字本身位置与字号完全不变。
                      child: GestureDetector(
                        key: const ValueKey('search-cancel-btn'),
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onCancel,
                        child: SizedBox(
                          height: widget.height,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.only(left: 12),
                              child: Text(
                                '取消',
                                style: MeiloType.body(tracking).copyWith(
                                  color: brandAccent,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// iOS 26 悬浮液态玻璃搜索 Dock。
///
/// 钉在页面底部、键盘上方；搜索胶囊走真 [navGlassShell]，右侧可挂一枚
/// 同材质的圆形动作键（关闭 / 取消）。滚动视图请用 [dockHeight] + 16
/// 预留底部净空，免得最后一行被玻璃盖住。
class IosFloatingSearchDock extends StatelessWidget {
  const IosFloatingSearchDock({
    super.key,
    required this.controller,
    this.focusNode,
    this.placeholder = '搜索',
    this.autofocus = false,
    this.textStyle,
    this.placeholderStyle,
    this.iconColor,
    this.clearSemanticLabel = '清空搜索',
    this.dark,
    this.onSubmitted,
    this.onActionTap,
    this.actionSemanticLabel = '关闭搜索',
    this.actionKey,
    this.actionIcon,
    this.hasActiveTrack = false,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String placeholder;
  final bool autofocus;
  final TextStyle? textStyle;
  final TextStyle? placeholderStyle;
  final Color? iconColor;
  final String clearSemanticLabel;
  final bool? dark;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onActionTap;
  final String actionSemanticLabel;
  final Key? actionKey;
  final IconData? actionIcon;
  final bool hasActiveTrack;

  /// 滚动视图预留的净空基准：50dp 胶囊 + 16dp dockBottom + 4dp 呼吸。
  static const double dockHeight = MeiloSkin.dockMiniHeight + MeiloSkin.dockBottom + 4;

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? iosIsDark(context);

    // 键盘弹起时贴键盘上沿 +10；否则恒占最底部 dock 槽位。
    // MiniPlayerCapsule 现在浮在 Search 层上方（main.dart 里抬高 58dp），
    // 所以这里不再为它额外让出 68dp —— hasActiveTrack 仅留作调用兼容。
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final double restBottom = safeBottom + MeiloSkin.dockBottom;
    final double bottomPad = viewInsetsBottom > 0
        ? math.max(restBottom, viewInsetsBottom + 10)
        : restBottom;

    // 不铺任何不透明 scrim：玻璃背后保留原样内容，Liquid Glass 折射透镜
    // 才有 vibrant 的背景可采样。搜索胶囊与动作键共享一次背景读取。
    return GlassBackdropGroup(
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.fromLTRB(
              MeiloSkin.dockSide,
              10,
              MeiloSkin.dockSide,
              bottomPad,
            ),
            child: _buildDockRow(isDark),
          ),
        ],
      ),
    );
  }

  /// 纯净的搜索行：Expanded 胶囊 + 可选玻璃动作键，全程零额外离屏层，
  /// premium 玻璃的折射采样链一字不变。
  Widget _buildDockRow(bool isDark) {
    final Widget field = IosSearchField(
      controller: controller,
      focusNode: focusNode,
      placeholder: placeholder,
      height: MeiloSkin.dockMiniHeight,
      autofocus: autofocus,
      textStyle: textStyle,
      placeholderStyle: placeholderStyle,
      iconColor: iconColor,
      clearSemanticLabel: clearSemanticLabel,
      dark: isDark,
      onSubmitted: onSubmitted,
      glass: true,
      glassQuality: GlassQuality.premium,
      showCancel: false,
    );
    final Widget? action = onActionTap == null
        ? null
        : IosGlassPillButton(
            key: actionKey,
            width: MeiloSkin.dockMiniHeight,
            height: MeiloSkin.dockMiniHeight,
            quality: GlassQuality.premium,
            semanticLabel: actionSemanticLabel,
            dark: isDark,
            onTap: onActionTap,
            child: Icon(
              actionIcon ?? AppIcons.close,
              size: 20,
              color: MeiloSkin.text(isDark),
            ),
          );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(child: field),
        if (action != null) ...<Widget>[
          const SizedBox(width: MeiloSkin.gapTight),
          action,
        ],
      ],
    );
  }
}
