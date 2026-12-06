import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// 动效的统一刻度 —— 全站时长、物理弹簧与动量预测的唯一来源。
///
/// 时长收敛成五档，按语义命名而不是按毫秒：
///
///   press  90  · 手指落在控件上的即时反馈（按下态）
///   fast  150  · 小面积状态切换（图标互换、文字颜色、开关）
///   base  200  · 常规容器变形（胶囊位移、芯片切换、面板展开）
///   slow  260  · 大块内容进出（抽屉、提示条、播放条涨落）
///   page  320  · 整页进出（播放页展开）
///
/// 交互式控件优先使用 [spring] 物理弹簧与 [projectMomentum] 惯性落点预测
/// （Apple Fluid Interfaces 口径），可随时打断并承接当前速度。
class Motion {
  const Motion._();

  static const Duration press = Duration(milliseconds: 90);
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration base = Duration(milliseconds: 200);
  static const Duration slow = Duration(milliseconds: 260);
  static const Duration page = Duration(milliseconds: 320);

  /// 进场：起步快、收尾长，专门给"从屏幕边缘或底部长出来的东西"。
  static const Curve enter = Cubic(0.16, 1, 0.3, 1);

  /// 出场：加速离开，用户已经决定走了就别拖。
  static const Curve exit = Curves.easeIn;

  /// 同一控件内部的状态切换（Material 的 standard easing）。
  static const Curve standard = Cubic(0.4, 0.0, 0.2, 1);

  /// 回弹过冲（[TapPop] 等轻量回弹）。
  static const Curve pop = Curves.easeOut;

  /// Apple 风格弹性归位曲线（用于隐式动画抬手回弹、分段胶囊落位）。
  static const Curve springSettle = Cubic(0.22, 1.08, 0.36, 1.0);

  /// Apple WWDC 弹簧构造器：用直觉化的 `response`（响应周期，秒）和
  /// `dampingRatio`（阻尼比：`1.0` 临界无过冲，`< 1.0` 带轻弹）生成弹簧。
  static SpringDescription spring({
    double response = 0.35,
    double dampingRatio = 1.0,
  }) {
    final safeResponse = response.clamp(0.05, 2.0);
    final omega = (2 * math.pi) / safeResponse;
    final stiffness = omega * omega;
    return SpringDescription.withDampingRatio(
      mass: 1.0,
      stiffness: stiffness,
      ratio: dampingRatio.clamp(0.1, 2.0),
    );
  }

  /// Apple Fluid Interfaces 指数衰减动量投影：
  /// 根据松手瞬时速度（px/s）预测惯性自然滑行距离（px），再据此选最近落点。
  static double projectMomentum(
    double velocityPxPerSec, {
    double decelerationRate = 0.992,
  }) {
    final d = decelerationRate.clamp(0.90, 0.9995);
    return (velocityPxPerSec / 1000.0) * d / (1.0 - d);
  }

  /// 系统是否要求「减少动态效果」（开发者选项 / 无障碍设置）。
  ///
  /// 手机设置里打开它的人，多半是被动画晃到头晕、或是需要极低延迟；
  /// 位移与缩放一律给零，只留淡入淡出。
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeOf(context)?.disableAnimations ?? false;

  /// 按系统设置解析时长：要求减弱时直接落到终态。
  ///
  /// 只能用在不带 `const` 的隐式动画上；需要 const 的静态部件继续用
  /// [press] / [fast] 这类常量，那些动效位移足够小，不构成负担。
  static Duration of(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;
}
