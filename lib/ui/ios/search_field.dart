/// iOS 搜索框：胶囊底 + 前置放大镜 + 有字才出现的清空键。
///
/// 取代 lib/ui/surface.dart 里那个 SurfaceSearchField（那一版是「不透明纸面」
/// 时期的产物，底色走 SurfaceTone，字重也不跟全局字间距）。行为一致：
/// 受控 controller、可选 focusNode、autofocus、回车走 search。
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Colors;

import '../../core/meilo_skin.dart';
import '../../core/meilo_type.dart';
import '../../core/motion.dart';
import '../../core/skin_controller.dart';
import 'app_icons.dart';
import 'kit.dart';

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

  @override
  State<IosSearchField> createState() => _IosSearchFieldState();
}

class _IosSearchFieldState extends State<IosSearchField> {
  /// 调用方没给 focusNode 时用这一份；有给时它始终保持 disposed，不进焦点树。
  FocusNode? _fallback;

  FocusNode get _effectiveFocus =>
      widget.focusNode ?? (_fallback ??= FocusNode());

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
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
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
      color: widget.placeholderStyle?.color ?? MeiloSkin.faint(isDark),
    );

    // 发丝描边：聚焦时借品牌色浮起来，静止时只留一层几乎看不见的玻璃边。
    final borderColor = focused
        ? brandAccent.withValues(alpha: isDark ? 0.55 : 0.45)
        : (isDark
            ? Colors.white.withValues(alpha: 0.11)
            : Colors.black.withValues(alpha: 0.06));

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: AnimatedContainer(
            height: widget.height,
            duration: reduced ? Duration.zero : Motion.fast,
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              // 液态玻璃：半透明表面 + 聚焦时一丝抬升，底下的取色画布能透上来。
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
                        color: brandAccent.withValues(
                          alpha: isDark ? 0.18 : 0.12,
                        ),
                        blurRadius: 12,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : const <BoxShadow>[],
            ),
            child: Row(
              children: [
                const SizedBox(width: 14),
                AnimatedContainer(
                  // 放大镜从静止的淡色平滑染向品牌强调色，和胶囊同一条曲线。
                  duration: reduced ? Duration.zero : Motion.fast,
                  curve: Curves.easeOut,
                  color: focused ? brandAccent : muted,
                  child: const Icon(AppIcons.searchCupertino, size: 18),
                ),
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
                    if (value.text.isEmpty) return const SizedBox(width: 14);
                    return Semantics(
                      label: widget.clearSemanticLabel,
                      button: true,
                      // P2-13：清除键的热区原来只有 17dp 字形那一小块（上下都点不到），
                      // 现在把点按层撑到整行高（= 胶囊的 height，44），视觉尺寸不变。
                      // 注意 Center 放在 GestureDetector **里面**：反过来的话
                      // Center 会先把子级收成字形大小，命中区又缩回去了。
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
            ),
          ),
        ),
        // Apple Music 的「取消」从胶囊右侧展开：宽度与透明度一起动，Motion.reduced
        // 下 Duration.zero 即时切换。showCancel=false 时整段宽度为 0，老调用方不变。
        AnimatedSize(
          duration: reduced ? Duration.zero : Motion.fast,
          curve: Curves.easeOut,
          alignment: Alignment.centerLeft,
          child: AnimatedOpacity(
            duration: reduced ? Duration.zero : Motion.fast,
            curve: Curves.easeOut,
            opacity: cancelVisible ? 1 : 0,
            child: cancelVisible
                ? Semantics(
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
                  )
                : const SizedBox(width: 0),
          ),
        ),
      ],
    );
  }
}
