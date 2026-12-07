import 'package:flutter/material.dart';

import '../core/motion.dart';

/// 按下态原语：把「手指落下去之后界面要有反应」这一件事收成一个组件。
///
/// 此前全站的可点元素（列表行、药丸、圆形图标按钮、分段控件）都直接建在
/// 裸 [GestureDetector] 上：点下去到松手之间屏幕毫无变化，只有导航发生时才
/// 看到结果。观感上像"按了没反应"，尤其在玻璃/极光背景上没有涟漪可以兜底。
///
/// 这里只做两件正确的事：
/// 1. 反馈走 Flutter 的手势竞技场 —— 用于判定的手势与真正的点击完全相同，
///    于是在列表里下拉时不会误亮（拖拽一赢，tap 就被取消）。
/// 2. 反馈只画颜色/缩放，不改任何布局尺寸，所以不会挤压邻近内容。
///
/// 撤销：把调用方换回裸 `GestureDetector` 即可，本组件不持有任何全局状态。
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.builder,
    this.onTap,
    this.onLongPress,
    this.onPressedChanged,
    this.behavior = HitTestBehavior.opaque,
  });

  /// 收到当前按下状态，由调用方决定高亮形式（叠色 / 缩放 / 降透明）。
  final Widget Function(BuildContext context, bool pressed) builder;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// 按下状态外露给容器自己驱动动效（例如底栏按住时给玻璃通电）。
  ///
  /// 与 [builder] 拿到的 pressed 完全同步，但**不需要重建子树**：容器可以只
  /// 把进度喂给一个 [AnimationController]，玻璃按帧改参数，标签和图标不动。
  final ValueChanged<bool>? onPressedChanged;

  final HitTestBehavior behavior;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _pressed = false;

  /// 已经进 dispose 了。
  ///
  /// [GestureDetector] 在 dispose 时会把还活着的 [TapGestureRecognizer] 一起
  /// 释放，释放过程会回调一次 `onTapCancel`（框架调试模式下会把它标成
  /// incidental/spontaneous cancel）。那一下如果照常走 [setState] 并通知
  /// `onPressedChanged`，容器就会在拆元素途中去查 MediaQuery / 碰已释放的
  /// 控制器 —— 换 Tab 时底栏正好这样被重建过一次。
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _set(bool v) {
    if (_disposed || _pressed == v || !mounted) return;
    setState(() => _pressed = v);
    widget.onPressedChanged?.call(v);
  }

  @override
  Widget build(BuildContext context) {
    final interactive = widget.onTap != null || widget.onLongPress != null;
    final body = widget.builder(context, interactive && _pressed);
    if (!interactive) return body;
    return GestureDetector(
      behavior: widget.behavior,
      onTapDown: (_) => _set(true),
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: body,
    );
  }
}

/// Apple Music 风格的卡片按压原语：在 [Pressable] 的手势判定之上叠一层
/// 短暂的缩放和圆角压暗，适用于封面卡、歌单卡、榜单卡。
///
/// 与 [Pressable] 一样不改任何布局尺寸；[Motion.reduced] 打开时直接停在
/// 静止态（scale 1、无叠色），只保留点击回调。
class AppleCardPressable extends StatefulWidget {
  const AppleCardPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.96,
    this.borderRadius = 10,
    this.enableDimOverlay = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// 按下时的缩放到比例（默认与 Apple Music 一致的 0.96）。
  final double pressedScale;

  /// 压暗叠层的圆角半径；用 ClipRRect 裁切，不改动 child 自身。
  final double borderRadius;

  /// 是否叠加一层很浅的圆角压暗（默认开启）。
  final bool enableDimOverlay;

  @override
  State<AppleCardPressable> createState() => _AppleCardPressableState();
}

class _AppleCardPressableState extends State<AppleCardPressable> {
  /// 一旦按下过就置 true：此后（含抬手回弹）都保留完整动画层，让回弹动画
  /// 正常播放。从未按下过的静止/滚动态保持零 AnimationController / ClipRRect /
  /// Stack，避免每屏数十张卡片滚动进出视口时反复创建销毁动画控制器。
  bool _engaged = false;

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    return Pressable(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      builder: (context, pressed) {
        // 按下瞬间锁定完整材质层：builder 正因 Pressable 的 setState 重建，
        // 这里直接改字段即可，本帧就会返回完整树，无需再次 setState。
        if (pressed) _engaged = true;

        // Apple 非对称按压手感：按下 90ms 即时下沉，抬手 200ms 弹性回位。
        final duration = reduced
            ? Duration.zero
            : (pressed ? Motion.press : Motion.base);
        final curve = pressed ? Curves.easeOutCubic : Motion.springSettle;

        // 静止 / 滚动态（从未被按下）：只保留 AnimatedScale（对外契约 / 既有
        // 测试按它读 scale），砍掉 ClipRRect + Stack + AnimatedOpacity 这三层
        // 与它们各自的一个 AnimationController —— 每屏数十张卡片滚动进出
        // 视口时的控制器/裁剪层分配量直接减少 2/3。
        final Widget body = !_engaged && !pressed
            ? widget.child
            : ClipRRect(
                borderRadius: BorderRadius.circular(widget.borderRadius),
                child: Stack(
                  children: [
                    widget.child,
                    if (widget.enableDimOverlay && !reduced)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: AnimatedOpacity(
                            opacity: pressed ? 1.0 : 0.0,
                            duration: duration,
                            curve: Curves.easeOutCubic,
                            child: ColoredBox(
                              color: pressHighlight(
                                context,
                                dark: 0.10,
                                light: 0.08,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );

        return AnimatedScale(
          scale: pressed && !reduced ? widget.pressedScale : 1.0,
          duration: duration,
          curve: curve,
          child: body,
        );
      },
    );
  }
}

/// 按下时叠在内容上的一层半透明色（深色底提亮、浅色底压暗）。
///
/// 数值刻意压得很低：这是"确认收到了"，不是按钮动画。
Color pressHighlight(
  BuildContext context, {
  double dark = 0.07,
  double light = 0.055,
}) {
  return Theme.of(context).brightness == Brightness.dark
      ? Colors.white.withValues(alpha: dark)
      : Colors.black.withValues(alpha: light);
}
