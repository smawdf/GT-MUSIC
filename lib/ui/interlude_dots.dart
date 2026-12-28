import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 间奏 / 前奏的呼吸点。规格整段移植自 AMLL
/// （amll-dev/applemusic-like-lyrics `packages/core/src/lyric-player/base/interlude-dots.ts`）。
///
/// 原实现的取值：3 个点、直径 0.3em、点间距 0.18em（源码注释写明 gap:直径 = 0.6:1）、
/// 呼吸周期 4000ms、scale 0.4↔1.25、opacity 0.2↔0.9、入场 stagger 80ms + 750ms 淡入、
/// 退出 750ms 后再 250ms 淡出、缓动 bezier(0.56, 0.01, 0.45, 1)。
///
/// 为什么值得加：整段纯音乐的时候歌词区是死的 —— 上一句唱完就定在那里，
/// 下一句还有十几秒才来，屏幕上没有任何「还在放」的迹象。三个点一呼吸，
/// 这块区域就从静止变成有生命，而且它出现的位置就是下一句要顶上来的位置。
class InterludeDotsPolicy {
  const InterludeDotsPolicy._();

  static const int count = 3;
  static const double diameterEm = 0.3;
  static const double gapEm = 0.18;
  static const Duration period = Duration(milliseconds: 4000);
  static const double scaleMin = 0.4;
  static const double scaleMax = 1.25;
  static const double alphaMin = 0.2;
  static const double alphaMax = 0.9;
  static const Duration enterStagger = Duration(milliseconds: 80);
  static const Duration enterFade = Duration(milliseconds: 750);
  static const Duration exitHold = Duration(milliseconds: 750);
  static const Duration exitFade = Duration(milliseconds: 250);

  static double diameter(double em) => em * diameterEm;

  static double gap(double em) => em * gapEm;

  /// 整行占位高度：点直径 + 上下各 0.35em 呼吸余量（scale 1.25 也不出框）。
  static double rowHeight(double em) => diameter(em) + em * 0.7;

  /// 第 [index] 个点在归一化时间 [t]（0..1，对应一轮 [period]）的呼吸量，0..1。
  ///
  /// 三点按 [enterStagger] 错峰：一个正弦包络沿水平方向依次点亮，
  /// 不是三个点同时一起胀缩 —— 后者像心跳，前者才像「正在等待」。
  static double breathe(int index, double t) {
    final shift = enterStagger.inMilliseconds / period.inMilliseconds;
    final phase = (t - index * shift) % 1.0;
    return 0.5 - 0.5 * math.cos(2 * math.pi * phase);
  }

  static double scaleOf(int index, double t) =>
      scaleMin + (scaleMax - scaleMin) * breathe(index, t);

  static double alphaOf(int index, double t) =>
      alphaMin + (alphaMax - alphaMin) * breathe(index, t);

  /// 真实进度模式下单颗圆点的蓄能缩放：随 [dotProgress]（0..1）单调平滑从
  /// [scaleMin] 放大到 1.0 并保持饱满，直到末尾交给 [exitScale] 统一收场，
  /// 避免套用循环余弦导致已充满的点反向缩回最小尺寸。
  static double chargeScale(double dotProgress) {
    final p = dotProgress.clamp(0.0, 1.0);
    final eased = p * p * (3 - 2 * p);
    return scaleMin + (1.0 - scaleMin) * eased;
  }

  /// [overallProgress]（0..1）里第 [index] 个点充到几成（0..1）。
  ///
  /// 0.00..0.90 这段三个点依次充满：第 0 颗在 [0.00, 0.30]、第 1 颗在
  /// [0.30, 0.60]、第 2 颗在 [0.60, 0.90]。每颗的进度是它那一小段的
  /// 线性插值并夹到 0..1；0.90 之后三点全满，交给 [exitScale] 收场。
  static double dotProgress(int index, double overallProgress) {
    if (index < 0 || index >= count) return 0.0;
    final p = overallProgress.clamp(0.0, 1.0);
    const fill = 0.9 / count; // 0.30
    final slot = index * fill; // 0, 0.30, 0.60
    return ((p - slot) / fill).clamp(0.0, 1.0).toDouble();
  }

  /// 0.90..1.00 的 pop-out 收场缩放（1 → 0，smoothstep 缓入缓出）。
  ///
  /// 前 90% 保持原尺寸（三个点正在依次充满），只有最后 10% 缩出去 ——
  /// 歌词马上要顶上来了，点必须在那一瞬让位，不能跟字挤在一起。
  static double exitScale(double overallProgress) {
    final p = overallProgress.clamp(0.0, 1.0);
    if (p <= 0.9) return 1.0;
    if (p >= 1.0) return 0.0;
    final u = (p - 0.9) / 0.1;
    return 1.0 - u * u * (3 - 2 * u);
  }
}

/// 三个呼吸点。只在间奏（上一句唱完到下一句开口的空档 ≥ 10s）和前奏时出现。
class InterludeDots extends StatefulWidget {
  const InterludeDots({
    super.key,
    required this.em,
    required this.color,
    this.progress,
  });

  /// 1em 对应的逻辑像素（用歌词主字号，跟着字号设置一起缩放）。
  final double em;
  final Color color;

  /// 可选的真实空档进度（0..1）。
  ///
  /// null（默认）：维持原来的无限呼吸动画，既有 interlude_dots_test 逐像素不变。
  /// 非 null：三个点按 [InterludeDotsPolicy.dotProgress] 依次充能，最后 10%
  /// 按 [InterludeDotsPolicy.exitScale] 缩出并让位给即将唱出的那一行。
  final double? progress;

  @override
  State<InterludeDots> createState() => _InterludeDotsState();
}

class _InterludeDotsState extends State<InterludeDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: InterludeDotsPolicy.period,
  );

  void _syncTicker() {
    final shouldRepeat =
        widget.progress == null && !MediaQuery.disableAnimationsOf(context);
    if (shouldRepeat) {
      if (!_c.isAnimating) _c.repeat();
    } else if (_c.isAnimating) {
      _c.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant InterludeDots oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = InterludeDotsPolicy.diameter(widget.em);
    final gap = InterludeDotsPolicy.gap(widget.em);
    final progress = widget.progress;
    final reduced = MediaQuery.disableAnimationsOf(context);

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: reduced ? Duration.zero : InterludeDotsPolicy.enterFade,
      curve: Curves.easeOut,
      builder: (context, enter, child) => AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          final t = _c.value;
          final exit = progress == null
              ? 1.0
              : InterludeDotsPolicy.exitScale(progress);
          return SizedBox(
            height: InterludeDotsPolicy.rowHeight(widget.em),
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  for (var i = 0; i < InterludeDotsPolicy.count; i++) ...[
                    if (i > 0) SizedBox(width: gap),
                    Transform.scale(
                      scale: reduced
                          ? exit
                          : (progress == null
                              ? InterludeDotsPolicy.scaleOf(i, t)
                              : InterludeDotsPolicy.chargeScale(
                                    InterludeDotsPolicy.dotProgress(i, progress),
                                  ) *
                                  exit),
                      child: Container(
                        width: d,
                        height: d,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.color.withValues(
                            alpha: _dotAlpha(i, progress, t, enter, exit),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  double _dotAlpha(
    int i,
    double? progress,
    double t,
    double enter,
    double exit,
  ) {
    final base = progress == null
        ? InterludeDotsPolicy.alphaOf(i, t)
        : InterludeDotsPolicy.alphaMin +
            (InterludeDotsPolicy.alphaMax - InterludeDotsPolicy.alphaMin) *
                InterludeDotsPolicy.dotProgress(i, progress);
    return (base * enter * exit).clamp(0.0, 1.0).toDouble();
  }
}
