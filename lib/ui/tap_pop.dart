import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../core/motion.dart';

/// 点一下就「弹」一下的物理弹簧按键原语（Apple Fluid Interfaces 口径）。
///
/// - 按下：临界阻尼快响应弹簧收至 [pressedScale]，跟手无延迟；
/// - 松手：欠阻尼弹簧携正向初速弹起并轻微越过 1.0 后自然归位；
/// - 中途再次连点：直接继承当前 live 位置与速度无缝重定目标，不硬切、不锁输入；
/// - 系统开启「减少动态效果」时直接落位，不跑过渡与过冲。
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
  static final SpringDescription _downSpring = Motion.spring(
    response: 0.14,
    dampingRatio: 1.0,
  );
  static final SpringDescription _releaseSpring = Motion.spring(
    response: 0.28,
    dampingRatio: 0.52,
  );
  static const Tolerance _springTolerance = Tolerance(
    distance: 0.001,
    velocity: 0.005,
  );

  // unbounded 才能越过 1.0 做真实物理过冲。
  late final AnimationController _c = AnimationController.unbounded(
    vsync: this,
    value: 1,
  );

  @override
  void didUpdateWidget(covariant TapPop oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 按压中途被禁用时立刻中止弹簧并回到 1.0，避免按钮永久卡在 0.92 缩放态。
    if (!_enabled && (_c.isAnimating || (_c.value - 1.0).abs() > 0.0001)) {
      _c.stop();
      _c.value = 1.0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  void _down() {
    if (!_enabled) return;
    if (_reduce) {
      _c.stop();
      _c.value = widget.pressedScale;
      return;
    }
    _c.animateWith(
      SpringSimulation(
        _downSpring,
        _c.value,
        widget.pressedScale,
        _c.velocity,
        tolerance: _springTolerance,
        snapToEnd: true,
      ),
    );
  }

  void _release() {
    if (!_enabled) return;
    if (_reduce) {
      _c.stop();
      _c.value = 1;
      return;
    }
    // 即使极速轻点（按下未及缩到位就抬手）也赋予清晰向上的弹簧初速，
    // 让按钮自然轻弹归位；连点打断时则直接承接当前速度。
    final launchVelocity = math.max(_c.velocity, 2.2);
    _c.animateWith(
      SpringSimulation(
        _releaseSpring,
        _c.value,
        1.0,
        launchVelocity,
        tolerance: _springTolerance,
        snapToEnd: true,
      ),
    );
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
