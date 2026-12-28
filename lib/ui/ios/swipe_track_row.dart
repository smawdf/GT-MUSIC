import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../core/meilo_skin.dart';
import '../../core/meilo_type.dart';
import '../../core/motion.dart';
import 'app_icons.dart';

/// 触发一次动作所需的最小水平位移。
@visibleForTesting
const double kSwipeActionThreshold = 56.0;

/// 右滑「最后播放」的深拉阈值。
@visibleForTesting
const double kSwipeDeepThreshold = 128.0;

/// 手指跟手的最大位移；超出后按 [kSwipeOvershootDamping] 衰减。
@visibleForTesting
const double kSwipeMaxExtent = 168.0;

/// 超过最大位移之后的跟手阻尼（Apple 式软边界）。
const double kSwipeOvershootDamping = 0.25;

/// Apple Music 曲目行滑动手势。
///
/// 右滑浅拉 = 下一首播放、深拉 = 最后播放；左滑 = 收藏取消或移除。
/// 松手后动作面板与行内容一起弹性归位，行**不会**被移出树（所以不用
/// [Dismissible]）。底层色板只在拖动 / 回弹期间创建，静止态只有一层
/// [GestureDetector] 与 [Transform.translate]。
class AppleSwipeTrackRow extends StatefulWidget {
  const AppleSwipeTrackRow({
    super.key,
    required this.child,
    this.onPlayNext,
    this.onPlayLast,
    this.onToggleFavorite,
    this.isFavorite = false,
    this.onRemove,
    this.onLongPress,
    this.enabled = true,
    this.borderRadius = 0,
  });

  final Widget child;
  final VoidCallback? onPlayNext;
  final VoidCallback? onPlayLast;
  final VoidCallback? onToggleFavorite;
  final bool isFavorite;
  final VoidCallback? onRemove;

  /// Apple Music 风格长按菜单。与横向滑动手势同处一个竞技场：竖向长按时
  /// 横滑 recognizer 不会抢占，菜单照常出现。
  final VoidCallback? onLongPress;
  final bool enabled;
  final double borderRadius;

  @override
  State<AppleSwipeTrackRow> createState() => _AppleSwipeTrackRowState();
}

class _AppleSwipeTrackRowState extends State<AppleSwipeTrackRow>
    with SingleTickerProviderStateMixin {
  /// Apple 物理回弹弹簧（response 0.28s, dampingRatio 0.88）：松手自然弹性归位，
  /// 再次触摸可直接打断并无缝接管当前位置。
  static final SpringDescription _reboundSpring = Motion.spring(
    response: 0.28,
    dampingRatio: 0.88,
  );

  /// 懒创建的回弹控制器：从未横滑过的行（滚过 200 条歌里的绝大多数）不分配
  /// AnimationController / Ticker。旧的 `late final` 在 dispose 里一访问就会
  /// 凭空建一个控制器再立刻销毁，高速滚动时制造大量 GC 与 Ticker 抖动。
  AnimationController? _controller;

  AnimationController _ensureController() {
    return _controller ??= AnimationController.unbounded(
      vsync: this,
      value: _offset,
    )..addListener(_onRebound);
  }

  void _onRebound() {
    if (!mounted) return;
    final controller = _controller;
    if (controller == null) return;
    setState(() => _offset = controller.value);
  }

  double _offset = 0;
  bool _crossedAction = false;
  bool _crossedDeep = false;
  bool _pointerCancelled = false;

  VoidCallback? get _rightAction => widget.onPlayNext ?? widget.onPlayLast;
  VoidCallback? get _leftAction => widget.onRemove ?? widget.onToggleFavorite;
  bool get _gesturable =>
      widget.enabled && (_rightAction != null || _leftAction != null);

  double _damped(double raw) {
    final magnitude = raw.abs();
    if (magnitude <= kSwipeMaxExtent) return raw;
    // 超出最大位移后只按 25% 跟手，并留 24dp 的观察余量，避免手指飞出去。
    final clamped = kSwipeMaxExtent +
        math.min((magnitude - kSwipeMaxExtent) * kSwipeOvershootDamping, 24.0);
    return raw.isNegative ? -clamped : clamped;
  }

  void _setOffset(double raw) {
    // 手指再次按下 / 拖动时从当前画面值接管，不等待回弹动画结束。
    // 只在控制器确实存在（之前有过回弹）时才检查/停止，静止行零分配。
    if (_controller?.isAnimating ?? false) {
      _controller!.stop();
    }
    var next = _damped(raw);
    if (next > 0 && _rightAction == null) next = 0;
    if (next < 0 && _leftAction == null) next = 0;
    if (next == _offset) return;

    setState(() {
      _offset = next;
      _updateHaptics(next);
    });
  }

  /// 每段阈值只在跨过的那一帧震一次；退回阈值内后再越过会重新震。
  void _updateHaptics(double next) {
    if (next > 0) {
      final action = next >= kSwipeActionThreshold;
      final deep = widget.onPlayLast != null && next >= kSwipeDeepThreshold;
      if (action && !_crossedAction) HapticFeedback.lightImpact();
      if (deep && !_crossedDeep) HapticFeedback.mediumImpact();
      _crossedAction = action;
      _crossedDeep = deep;
    } else if (next < 0) {
      final action = next <= -kSwipeActionThreshold;
      if (action && !_crossedAction) HapticFeedback.lightImpact();
      _crossedAction = action;
      _crossedDeep = false;
    } else {
      _crossedAction = false;
      _crossedDeep = false;
    }
  }

  @override
  void didUpdateWidget(covariant AppleSwipeTrackRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!widget.enabled || !_gesturable) &&
        (_offset != 0 || (_controller?.isAnimating ?? false))) {
      _controller?.stop();
      _offset = 0;
      _crossedAction = false;
      _crossedDeep = false;
    }
  }

  void _settle({bool allowAction = true}) {
    _crossedAction = false;
    _crossedDeep = false;
    if (_offset == 0) return;
    final from = _offset;
    VoidCallback? action;
    if (allowAction) {
      if (from > 0) {
        if (widget.onPlayLast != null && from >= kSwipeDeepThreshold) {
          action = widget.onPlayLast;
        } else if (from >= kSwipeActionThreshold) {
          action = widget.onPlayNext;
        }
      } else if (from <= -kSwipeActionThreshold) {
        action = _leftAction;
      }
    }

    if (Motion.reduced(context)) {
      // 停止正在跑的动画（若有），否则直接归零，不必为此创建控制器。
      _controller?.stop();
      setState(() => _offset = 0);
      if (action != null) action();
      return;
    }

    final controller = _ensureController();
    controller.animateWith(
      SpringSimulation(
        _reboundSpring,
        from,
        0.0,
        controller.velocity,
        tolerance: const Tolerance(distance: 0.1, velocity: 1.0),
        snapToEnd: true,
      ),
    );
    if (action != null) action();
  }

  @override
  void dispose() {
    // 只有真正滑动过、控制器已存在的行才需要清理；从未横滑过的行
    // 这里全是 null，不再凭空创建再销毁一个 AnimationController + Ticker。
    _controller?.removeListener(_onRebound);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    // 手势套在整个组件外层：IosGroupedSliver 会为首尾行加 ClipRRect，
    // 命中层若塞进 Stack 内部会被那层裁掉，外置才能保证每行都能收到拖动。
    // 外包 Listener 捕获 PointerCancelEvent：Flutter 的 DragGestureRecognizer
    // 在拖动已开始后收到取消事件仍会回调 onHorizontalDragEnd，需据此禁止误执行动作。
    Widget wrap(Widget child) => Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _pointerCancelled = false,
      onPointerCancel: (_) => _pointerCancelled = true,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: _gesturable ? (_) {} : null,
        onHorizontalDragUpdate: _gesturable
            ? (d) => _setOffset(_offset + d.primaryDelta!)
            : null,
        onHorizontalDragEnd: _gesturable
            ? (_) {
                final cancelled = _pointerCancelled;
                _pointerCancelled = false;
                _settle(allowAction: !cancelled);
              }
            : null,
        onHorizontalDragCancel: _gesturable
            ? () {
                _pointerCancelled = false;
                _settle(allowAction: false);
              }
            : null,
        onLongPress: widget.onLongPress,
        child: child,
      ),
    );

    final Widget content = Transform.translate(
      key: const ValueKey<String>('apple-swipe-content'),
      offset: Offset(_offset, 0),
      child: widget.child,
    );

    // 始终保持 Stack 作为直接父节点（content 带稳定 ValueKey），避免起滑与
    // 归位瞬间在单子与 Stack 之间切换导致整行曲目卸载重建；色板仅在非零位移时构建。
    final radius = Radius.circular(widget.borderRadius);
    final fromLeft = _offset > 0;

    return wrap(
      Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          if (_offset != 0)
            // 色板从手指划过的那一侧展开：右滑露左侧、左滑露右侧。
            Positioned.fill(
              child: Align(
                alignment:
                    fromLeft ? Alignment.centerLeft : Alignment.centerRight,
                child: ClipRRect(
                  borderRadius: BorderRadius.horizontal(
                    left: fromLeft ? radius : Radius.zero,
                    right: fromLeft ? Radius.zero : radius,
                  ),
                  child: SizedBox(
                    width: _offset.abs(),
                    child: _buildActionPanel(),
                  ),
                ),
              ),
            ),
          content,
        ],
      ),
    );
  }

  Widget _buildActionPanel() {
    final action = _offset > 0 ? _rightAction : _leftAction;
    final Color color;
    final IconData icon;
    final String label;
    if (action == null) {
      color = Colors.transparent;
      icon = AppIcons.more;
      label = '';
    } else if (_offset > 0) {
      if (widget.onPlayLast != null && _offset >= kSwipeDeepThreshold) {
        color = const Color(0xFFFF9500);
        icon = AppIcons.queue;
        label = '最后播放';
      } else {
        color = const Color(0xFF5856D6);
        icon = AppIcons.play;
        label = '下一首播放';
      }
    } else if (widget.onRemove != null) {
      color = MeiloSkin.destructive(true);
      icon = AppIcons.delete;
      label = '移除';
    } else {
      // Apple Music 的收藏条恒为品牌绯红，不再跟随全局墨色强调色（旧版在
      // 默认主题下会露出一条纯黑 #000000 的动作条）。
      color = MeiloSkin.appleMusicRed(
        Theme.of(context).brightness == Brightness.dark,
      );
      icon = widget.isFavorite ? AppIcons.favoriteFilled : AppIcons.favorite;
      label = widget.isFavorite ? '取消收藏' : '收藏';
    }

    // FittedBox + Flexible：360dp 窄屏滑到最大位移时图标和文案也不会 RenderFlex overflow。
    return ColoredBox(
      color: color,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.center,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 20, color: Colors.white),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.style(
                    size: MeiloSkin.label,
                    weight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
