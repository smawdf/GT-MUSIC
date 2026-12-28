import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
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

/// 松手收尾用的临界阻尼弹簧：质量 1 / 刚度 380 / 阻尼比 1.0。
///
/// 刚度 380 对应自然角频率 ω≈19.5 rad/s（时间常数 ~51ms）：从半屏滑出
/// 约 0.4s 落定，跟手感与 Apple Music 的返回手势同一档。临界阻尼意味着
/// 无论释放速度多大都不会越过 0 / 1 两个端点 —— 动画永远停在页面边缘，
/// 不会把页面甩出去再弹回来。
final SpringDescription kEdgeSwipeSpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 380,
  ratio: 1.0,
);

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

/// 把松手时的 px/s 换算成「归一化进度 / 秒」，并夹在 ±8 之内。
///
/// 归一化的意义：同一个弹簧配方在 320dp 小屏与 480dp 大屏上给出**同样的
/// 手感**（走完 100% 屏宽所需的时间一致），而不是大屏看起来慢半拍。
/// 夹 ±8 是防呆：GestureDetector 偶尔会给出上千 px/s 的离谱速度，
/// 不夹会让弹簧第一帧就冲到端点、看起来像硬切。
double edgeSwipeNormalizedVelocity(double velocityPxPerSec, double width) {
  if (width <= 0) return 0;
  return (velocityPxPerSec / width).clamp(-8.0, 8.0);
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
///
/// 松手收尾不是固定时长的 `easeOut`，而是**继承手势速度的临界阻尼弹簧**
/// （见 [kEdgeSwipeSpring]）：快速右甩会顺着惯性一口气滑出去，慢慢拖过
/// 阈值再松手则是柔和的回弹 —— 两者都不倒放、不硬切。
class IosEdgeSwipeBack extends StatefulWidget {
  const IosEdgeSwipeBack({
    super.key,
    required this.child,
    required this.onDismiss,
    this.enabled = true,
    this.onProgressChanged,
    this.applyTranslation = true,
    this.drawShadow = true,
  });

  final Widget child;
  final VoidCallback onDismiss;
  final bool enabled;
  final ValueChanged<double>? onProgressChanged;

  /// 是否由本组件平移 [child]（`p * width`）。宿主自己算几何
  /// （如 `IosSubpageStack` 的整栈推入 / 退出）时传 false，避免平移两次。
  final bool applyTranslation;

  /// 是否由本组件画左缘那道 18dp 柔和投影。同上，宿主接管几何时传 false。
  final bool drawShadow;

  @override
  State<IosEdgeSwipeBack> createState() => _IosEdgeSwipeBackState();
}

class _IosEdgeSwipeBackState extends State<IosEdgeSwipeBack>
    with SingleTickerProviderStateMixin {
  /// 静态左缘投影：最大 alpha 0x47/255≈0.28，配合 Opacity((1-p)) 与原
  /// 0.28 * (1-p) 视觉完全一致；每帧只改 Opacity，不重建 Gradient 对象。
  static const _shadowDecoration = BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: <Color>[Color(0x00000000), Color(0x47000000)],
    ),
  );

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  double _progress = 0;
  TickerMode? _page;
  bool _pointerCancelled = false;

  // 每帧进度更新时复用手势识别器，仅重建平移内容和阴影。
  late final Widget _gestureZone = Positioned(
    key: const ValueKey<String>('ios-edge-swipe-zone-slot'),
    left: 0,
    top: 0,
    bottom: 0,
    width: kEdgeSwipeZoneWidth,
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _pointerCancelled = false,
      onPointerCancel: (_) => _pointerCancelled = true,
      child: GestureDetector(
        key: const ValueKey<String>('ios-edge-swipe-zone'),
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: _onDragStart,
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: _onDragEnd,
        onHorizontalDragCancel: _onDragCancel,
      ),
    ),
  );

  /// 本轮收尾动画的落点（0 = 回弹归位，1 = 滑出并提交返回）。
  double _settleTarget = 0;

  /// 是否有一段弹簧收尾动画在跑。落定时按 [_settleTarget] 对齐并提交。
  bool _settling = false;

  /// 本轮拖动是否已越过提交阈值（物理「卡位」），只响一次。
  bool _crossedCommit = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncFromController);
    _controller.addStatusListener(_onStatus);
  }

  @override
  void didUpdateWidget(covariant IosEdgeSwipeBack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      // 禁用瞬间立即中止在途回弹/滑出弹簧并清零进度，避免对下层页面误触发 onDismiss。
      _stopSettle();
      if (_progress != 0) {
        _progress = 0;
        _report(0);
      }
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_syncFromController);
    _controller.removeStatusListener(_onStatus);
    _controller.dispose();
    super.dispose();
  }

  void _syncFromController() {
    _setProgress(_controller.value.clamp(0.0, 1.0));
  }

  void _onStatus(AnimationStatus status) {
    if (!mounted || !_settling || !widget.enabled) return;
    if (status == AnimationStatus.forward ||
        status == AnimationStatus.reverse) {
      return;
    }
    // 弹簧是渐近的：落点还差一点点（< 1e-3）。这里按本轮的目标补齐精确值，
    // 免得宿主拿到 0.9996 这种「几乎归位」，父页边缘留下半像素的错位。
    final double target = _settleTarget;
    _settling = false;
    if (_controller.isAnimating) _controller.stop();
    _setProgress(target);
    if (target >= 1) widget.onDismiss();
  }

  void _report(double progress) {
    widget.onProgressChanged?.call(progress);
  }

  void _stopSettle() {
    if (_controller.isAnimating) _controller.stop();
    _settling = false;
    _crossedCommit = false;
  }

  void _setProgress(double progress) {
    if (progress == _progress) return;
    _progress = progress;
    if (!mounted) return;
    // 子页栈自己驱动平移和阴影时这里只转发进度，避免手势树再重建一次。
    if (widget.applyTranslation || widget.drawShadow) setState(() {});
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
    // 越过「松手就返回」的物理卡位时给一次选择反馈；回退 5% 后可再触发。
    if (!_crossedCommit && next >= kEdgeSwipeDismissFraction) {
      _crossedCommit = true;
      HapticFeedback.selectionClick();
    } else if (_crossedCommit &&
        next < kEdgeSwipeDismissFraction - 0.05) {
      _crossedCommit = false;
    }
  }

  void _finish(double velocityPxPerSec, {bool allowCommit = true}) {
    final width = MediaQuery.sizeOf(context).width;
    final commit =
        allowCommit &&
        shouldCommitEdgeSwipeBack(
          progress: _progress,
          velocityPxPerSec: velocityPxPerSec,
        );
    if (commit) HapticFeedback.lightImpact();

    final double target = commit ? 1.0 : 0.0;

    final reduced = Motion.reduced(context);
    if (reduced) {
      _stopSettle();
      _setProgress(target);
      if (commit) widget.onDismiss();
      return;
    }

    final double from = _progress.clamp(0.0, 1.0);
    if ((from - target).abs() < 1e-4) {
      _stopSettle();
      _setProgress(target);
      if (commit) widget.onDismiss();
      return;
    }

    _stopSettle();
    _settleTarget = target;
    _settling = true;
    // 弹簧从当前进度起跑，并继承释放瞬间的归一化速度：
    // 右甩（正速度）加速滑出，反向甩（负速度）先回一点再归位。
    _controller.value = from;
    _controller.animateWith(
      SpringSimulation(
        kEdgeSwipeSpring,
        from,
        target,
        edgeSwipeNormalizedVelocity(velocityPxPerSec, width),
      ),
    );
  }

  void _onDragEnd(DragEndDetails details) {
    final cancelled = _pointerCancelled;
    _pointerCancelled = false;
    _finish(
      cancelled ? 0 : (details.primaryVelocity ?? 0),
      allowCommit: !cancelled,
    );
  }

  void _onDragCancel() {
    _pointerCancelled = false;
    // 系统或手势竞技场打断拖动时一律回弹归位，绝不误提交返回退出。
    _finish(0, allowCommit: false);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final p = _progress;
    // 只暂停被拖动页内部的动画，手势自身的回弹控制器仍在外面运行。
    // 连续拖动期间只变位移，不逐帧更新整页的 TickerMode。
    final enabled = p == 0;
    if (_page?.enabled != enabled || _page?.child != widget.child) {
      _page = TickerMode(enabled: enabled, child: widget.child);
    }
    // 结构恒定：宿主接管平移时仍保留这层 Transform（只是位移为 0），
    // 免得 applyTranslation 一变就把整棵子树重建一次、丢掉滚动位置。
    final Widget body = Transform.translate(
      key: const ValueKey<String>('ios-edge-swipe-content'),
      offset: widget.applyTranslation ? Offset(p * width, 0) : Offset.zero,
      // 内侧缓存：跟手拖拽每帧只平移 GPU 位图，页面永不重栅格。
      child: RepaintBoundary(child: _page),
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
        if (widget.drawShadow && p > 0 && strength > 0)
          Positioned(
            key: const ValueKey<String>('ios-edge-swipe-shadow'),
            left: 0,
            top: 0,
            bottom: 0,
            width: shadowWidth,
            child: Transform.translate(
              offset: Offset(p * width - shadowWidth, 0),
              child: IgnorePointer(
                child: Opacity(
                  opacity: 1 - p,
                  child: const DecoratedBox(decoration: _shadowDecoration),
                ),
              ),
            ),
          ),
        if (widget.enabled) _gestureZone,
      ],
    );
  }
}
