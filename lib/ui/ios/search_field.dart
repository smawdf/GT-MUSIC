/// iOS 搜索框：胶囊底 + 前置放大镜 + 有字才出现的清空键。
///
/// 取代 lib/ui/surface.dart 里那个 SurfaceSearchField（那一版是「不透明纸面」
/// 时期的产物，底色走 SurfaceTone，字重也不跟全局字间距）。行为一致：
/// 受控 controller、可选 focusNode、autofocus、回车走 search。
library;

import 'package:flutter/cupertino.dart';

import '../../core/meilo_skin.dart';
import '../../core/meilo_type.dart';
import '../../core/motion.dart';
import '../../core/skin_controller.dart';
import 'app_icons.dart';
import 'kit.dart';

class IosSearchField extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final isDark = dark ?? iosIsDark(context);
    final tracking = iosTracking(context);
    final muted = iconColor ?? MeiloSkin.faint(isDark);
    final base = textStyle ?? MeiloType.body(tracking);
    final reduced = Motion.reduced(context);
    final cancelVisible = showCancel && onCancel != null;
    // 光标与「取消」跟着品牌强调色走：浅/深模式以及用户在外观页选的皮肤色
    // 都要和 Apple Music 那套一致，不能一个走墨色一个走绯红。
    final brandAccent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: MeiloSkin.segmentTrack(isDark),
              borderRadius: BorderRadius.circular(height / 2),
            ),
            child: Row(
              children: [
                const SizedBox(width: 14),
                Icon(AppIcons.searchCupertino, size: 18, color: muted),
                const SizedBox(width: 8),
                Expanded(
                  child: CupertinoTextField(
                    controller: controller,
                    focusNode: focusNode,
                    autofocus: autofocus,
                    padding: EdgeInsets.zero,
                    decoration: null,
                    cursorColor: brandAccent,
                    style: base.copyWith(color: MeiloSkin.text(isDark)),
                    placeholder: placeholder,
                    placeholderStyle:
                        placeholderStyle ??
                        base.copyWith(color: MeiloSkin.faint(isDark)),
                    textInputAction: TextInputAction.search,
                    onSubmitted: onSubmitted,
                  ),
                ),
                // 有字才出现的清空键，和 iOS 搜索框同一套节奏。
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: controller,
                  builder: (context, value, _) {
                    if (value.text.isEmpty) return const SizedBox(width: 14);
                    return Semantics(
                      label: clearSemanticLabel,
                      button: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: controller.clear,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Icon(
                            AppIcons.clearCircled,
                            size: 17,
                            color: muted,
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
                    child: GestureDetector(
                      key: const ValueKey('search-cancel-btn'),
                      behavior: HitTestBehavior.opaque,
                      onTap: onCancel,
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
                  )
                : const SizedBox(width: 0),
          ),
        ),
      ],
    );
  }
}
