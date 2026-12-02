import 'package:flutter/widgets.dart';

/// 动效的统一刻度 —— 全站时长与曲线的唯一来源。
///
/// 之前每个 AnimatedContainer / AnimationController 各自写一个
/// `Duration(milliseconds: 180|200|220|240|250|260)`，六个数彼此差 10-20ms，
/// 肉眼分不出来，但"这块比那块慢一点"就成了随手可改的临时决定；换一次页面
/// 里的动效风格要翻十几个文件。这里收敛成五档，按语义命名而不是按毫秒：
///
///   press  90  · 手指落在控件上的即时反馈（按下态）
///   fast  150  · 小面积状态切换（图标互换、文字颜色、开关）
///   base  200  · 常规容器变形（胶囊位移、芯片切换、面板展开）
///   slow  260  · 大块内容进出（抽屉、提示条、播放条涨落）
///   page  320  · 整页进出（播放页展开）
///
/// 曲线同理收敛成四支：进场快出慢收、出场直接加速离开、状态切换走标准
/// 缓动、回弹只给按压缩放用。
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

  /// 回弹过冲（[TapPop] 的 1.06 那一下）。
  static const Curve pop = Curves.easeOut;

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
