import 'package:flutter/material.dart';

import '../core/motion.dart';

/// 点一下就「弹」一下的按键原语。
///
/// 与 [Pressable] 的分工：Pressable 只报告按下态，回弹完全依赖手指停留的时间——
/// 一次快速点击（<100ms）里缩放刚起步就被拽回去，看上去像没动。这里把回弹交给
/// 组件自己持有：按下立刻缩（[Motion.press] 90ms），松手先冲到 1.06 再落回 1
/// （[Motion.fast] 一段，总共约 300ms），于是「轻点」和「按住」都有明确、
/// 手感一致的回应。
///
/// 系统开了「减少动态效果」时不跑这段：按下直接落到缩略值、松手直接回 1，
/// 反馈还在，晃动没了。
///
/// 只做变换、不改布局尺寸，所以不会挤压邻近内容；语义与长按判定仍走 Flutter
/// 手势竞技场，和裸 GestureDetector 完全一致。
class TapPop extends StatefulWidget {
  const TapPop({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.92,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// 按下时缩到多少（1 = 不缩）。
  final double pressedScale;

  @override
  State<TapPop> createState() => _TapPopState();
}

class _TapPopState extends State<TapPop> with SingleTickerProviderStateMixin {
  // unbounded 才能越过 1.0 做回弹过冲。
  late final AnimationController _c = AnimationController.unbounded(
    vsync: this,
    value: 1,
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  void _down() {
    if (!_enabled) return;
    if (_reduce) {
      _c.value = widget.pressedScale;
      return;
    }
    _c.animateTo(
      widget.pressedScale,
      duration: Motion.press,
      curve: Motion.pop,
    );
  }

  void _release() {
    if (!_enabled) return;
    if (_reduce) {
      _c.value = 1;
      return;
    }
    _c.animateTo(1.06, duration: Motion.fast, curve: Motion.pop).then((_) {
      if (!mounted) return;
      _c.animateTo(1, duration: Motion.fast, curve: Motion.pop);
    });
  }

  /// 系统要求减少动态效果：位移/缩放直接到位，不走动画。
  bool _reduce = false;

  @override
  Widget build(BuildContext context) {
    _reduce = Motion.reduced(context);
    final body = AnimatedBuilder(
      animation: _c,
      builder: (context, child) =>
          Transform.scale(scale: _c.value, child: child),
      child: widget.child,
    );
    if (!_enabled) return body;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _down(),
      onTapUp: (_) => _release(),
      onTapCancel: _release,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: body,
    );
  }
}
