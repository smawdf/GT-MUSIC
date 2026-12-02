import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/motion.dart';

/// iOS 左边缘跟手返回的手势热区宽度（dp）。
///
/// 严格限定在屏幕最左侧 24dp：再宽就会抢走页面中部
/// `AppleSwipeTrackRow` / `SnapRow` 的横向滑动手势。
const double kEdgeSwipeZoneWidth = 24.0;

/// 松手时判定「返回」的最小位移占比（屏宽的 35%）。
const double kEdgeSwipeDismissFraction = 0.35;

/// 松手时判定「返回」的最小向右甩速（px/s）。
const double kEdgeSwipeFlingVelocity = 650.0;

/// 下层页面视差跟进比例：-25% → 0（iOS 标准）。
const double kEdgeSwipeParallaxFactor = 0.25;

/// 松手时是否提交返回。
///
/// 快速右甩（>= [kEdgeSwipeFlingVelocity]）直接返回；否则位移过
/// [kEdgeSwipeDismissFraction] 且不是明显反向甩动（>=-150 px/s）也返回。
bool shouldCommitEdgeSwipeBack({
  required double progress,
  required double velocityPxPerSec,
}) {
  return velocityPxPerSec >= kEdgeSwipeFlingVelocity ||
      (progress >= kEdgeSwipeDismissFraction && velocityPxPerSec >= -150);
}

/// 下层页面在边缘返回期间的视差位移。
///
/// `p = 0` 时下层右移 `-25% * width`（从左侧露出），`p = 1` 时归零。
double edgeSwipeUnderlayShift(double progress, double width) =>
    -(1 - progress.clamp(0.0, 1.0)) * width * kEdgeSwipeParallaxFactor;

/// 给次级全屏页套一层 iOS 左边缘跟手返回。
///
/// 只有屏幕左侧 [kEdgeSwipeZoneWidth] 窄条内的横向拖动才会被本组件接住，
/// 页面中部一律留给子页面自己的横滑手势。拖动期间 [onProgressChanged]
/// 持续上报 0..1 的进度，宿主可用它做下层显现与视差。
class IosEdgeSwipeBack extends StatefulWidget {
  const IosEdgeSwipeBack({
    super.key,
    required this.child,
    required this.onDismiss,
    this.enabled = true,
    this.onProgressChanged,
  });

  final Widget child;
  final VoidCallback onDismiss;
  final bool enabled;
  final ValueChanged<double>? onProgressChanged;

  @override
  State<IosEdgeSwipeBack> createState() => _IosEdgeSwipeBackState();
}

class _IosEdgeSwipeBackState extends State<IosEdgeSwipeBack>
    with SingleTickerProviderStateMixin {
  static const Duration _commitDuration = Duration(milliseconds: 200);
  static const Duration _reboundDuration = Duration(milliseconds: 220);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _reboundDuration,
  );

  double _progress = 0;
  Animation<double>? _settleAnimation;
  void Function(AnimationStatus)? _commitStatusListener;

  void _onCommitStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    _progress = 0;
    _report(0);
    widget.onDismiss();
  }

  @override
  void dispose() {
    // P2-7：收口必须**无条件**做。原来的写法只有在 `_commitStatusListener`
    // 非空时才摘监听器，别的一概不管；而 `_settleAnimation` 的 tick 监听更是
    // 只在 `_stopSettle()` 里、且只有「正在动画」时才摘 —— 于是「松手让动画
    // 自然播完再销毁」这条最常见的路径上，CurvedAnimation 上还挂着一个指向
    // 已销毁 State 的 listener，controller 也带着 status 监听进 dispose。
    // 这里改成判空即摘/即放，和走到了哪条分支无关。
    _settleAnimation?.removeListener(_onSettleTick);
    _settleAnimation = null;
    if (_commitStatusListener != null) {
      _controller.removeStatusListener(_commitStatusListener!);
      _commitStatusListener = null;
    }
    _controller.dispose();
    super.dispose();
  }

  void _report(double progress) {
    widget.onProgressChanged?.call(progress);
  }

  void _stopSettle() {
    // P2-7：只有「停止播放」这一句需要判在动画中（controller 已经落定时再
    // stop() 会打断/回写无关状态）；摘监听与置空必须无条件执行。
    // 否则松手时 controller 已自然播完（isAnimating == false）的分支会直接
    // return，`_settleAnimation` 与 status 监听留在原地，下一次 _finish 再叠加
    // 一层 —— 监听器泄漏，最终 tick 回调越积越多。
    if (_controller.isAnimating) {
      _controller.stop();
    }
    _settleAnimation?.removeListener(_onSettleTick);
    _settleAnimation = null;
    if (_commitStatusListener != null) {
      _controller.removeStatusListener(_commitStatusListener!);
      _commitStatusListener = null;
    }
  }

  void _onSettleTick() {
    if (!mounted) return;
    final p = _settleAnimation!.value;
    if (p == _progress) return;
    setState(() => _progress = p);
    _report(p);
  }

  void _setProgress(double progress) {
    if (progress == _progress) return;
    setState(() => _progress = progress);
    _report(progress);
  }

  void _onDragStart(DragStartDetails details) {
    _stopSettle();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final width = MediaQuery.sizeOf(context).width;
    if (width <= 0) return;
    final dx = details.primaryDelta ?? 0;
    final next = ((_progress * width + dx).clamp(0.0, width)) / width;
    _setProgress(next.clamp(0.0, 1.0));
  }

  void _finish(double velocityPxPerSec) {
    final commit = shouldCommitEdgeSwipeBack(
      progress: _progress,
      velocityPxPerSec: velocityPxPerSec,
    );
    if (commit) HapticFeedback.lightImpact();

    final reduced = Motion.reduced(context);
    if (reduced) {
      _stopSettle();
      if (commit) {
        _setProgress(1.0);
        widget.onDismiss();
      } else {
        _setProgress(0.0);
      }
      return;
    }

    final target = commit ? 1.0 : 0.0;
    final duration = commit ? _commitDuration : _reboundDuration;
    final from = _progress;
    _stopSettle();
    _controller.duration = duration;
    final curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    final animation = Tween<double>(begin: from, end: target).animate(curved);
    _settleAnimation = animation;
    animation.addListener(_onSettleTick);
    _controller.reset();
    _controller.forward(from: 0);
    if (commit) {
      _commitStatusListener = _onCommitStatus;
      _controller.addStatusListener(_onCommitStatus);
    }
  }

  void _onDragEnd(DragEndDetails details) {
    _finish(details.primaryVelocity ?? 0);
  }

  void _onDragCancel() {
    _finish(0);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final p = _progress;
    final Widget body = Transform.translate(
      key: const ValueKey<String>('ios-edge-swipe-content'),
      offset: Offset(p * width, 0),
      child: widget.child,
    );

    const double shadowWidth = 18.0;
    final double strength = (1 - p.clamp(0.0, 1.0)) * 0.28;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          key: const ValueKey<String>('ios-edge-swipe-body-slot'),
          child: body,
        ),
        if (p > 0 && strength > 0)
          Positioned(
            key: const ValueKey<String>('ios-edge-swipe-shadow'),
            left: p * width - shadowWidth,
            top: 0,
            bottom: 0,
            width: shadowWidth,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      const Color(0x00000000),
                      Color.fromRGBO(0, 0, 0, strength),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (widget.enabled)
          Positioned(
            key: const ValueKey<String>('ios-edge-swipe-zone-slot'),
            left: 0,
            top: 0,
            bottom: 0,
            width: kEdgeSwipeZoneWidth,
            child: GestureDetector(
              key: const ValueKey<String>('ios-edge-swipe-zone'),
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: _onDragStart,
              onHorizontalDragUpdate: _onDragUpdate,
              onHorizontalDragEnd: _onDragEnd,
              onHorizontalDragCancel: _onDragCancel,
            ),
          ),
      ],
    );
  }
}
