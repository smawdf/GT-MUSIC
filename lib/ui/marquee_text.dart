import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/motion.dart';

/// 单行「溢出才滚」的文字，照 MeiloX `AppleMusicMarqueeText.kt` 的行为参数。
///
/// 三条规则与原版一致：
/// 1. **不溢出就是普通 Text** —— 不建 ticker、不挂 shader、不裁边，静态时零成本；
/// 2. 溢出时先停 [MarqueeText.leading] 让人读，只滚到「尾巴露出来」为止
///    （不把整段推出视野），再停 [MarqueeText.trailing] 回位重来；
/// 3. 速度按视口宽算（[marqueeVelocity]），宽屏上不会滚得比窄屏快得没边。

/// 滚动速度：视口宽 / 13.5 dp per second（`velocity = viewportWidth / 13.5`）。
double marqueeVelocity(double viewportWidth) =>
    math.max(viewportWidth / 13.5, 1);

/// 这段文字在 [viewportWidth] 里放不下吗。
///
/// 原版判据是 `textWidth + edgeWidth > size.width`：右侧要留出一段渐隐边，
/// 文字正好顶到边时也算溢出 —— 否则最后一个字会被硬切。
bool marqueeOverflows({
  required double textWidth,
  required double viewportWidth,
  required double edgeWidth,
}) {
  if (viewportWidth <= 0) return false;
  return textWidth + edgeWidth > viewportWidth;
}

/// 一轮要滚多远：**只滚溢出那一截**。
///
/// 原版（MeiloX `AppleMusicMarqueeText.kt`）是把整段文字连同结尾空隙一起推出
/// 视野，迷你条上就会看到「标题只剩半截、右边一片空白」，等回到起点才重新
/// 出现（2026-11-03 YG 指出「不用滚完吧」）。改成滚到「最后一个字连同右侧
/// 渐隐边露出来」为止（`textWidth + edgeWidth - viewportWidth`），再多走一段
/// [spacing] 当呼吸，然后回位。
double marqueeTravel({
  required double textWidth,
  required double viewportWidth,
  required double edgeWidth,
  required double spacing,
}) {
  final overflow = textWidth + edgeWidth - viewportWidth;
  return math.max(overflow + spacing, spacing);
}

/// 整轮时长 = 起步等待 + 滚动 + 收尾等待。
Duration marqueeCycle({
  required double travel,
  required double velocity,
  Duration leading = const Duration(seconds: 3),
  Duration trailing = const Duration(seconds: 3),
}) {
  final ms = (travel / velocity * 1000).round();
  return leading + Duration(milliseconds: math.max(ms, 1)) + trailing;
}

/// 滚动发生在整轮里的哪一段（起步等待之后、收尾等待之前）。
double marqueeScrollBegin({
  required double travel,
  required double velocity,
  Duration leading = const Duration(seconds: 3),
  Duration trailing = const Duration(seconds: 3),
}) {
  final total =
      leading.inMilliseconds +
      trailing.inMilliseconds +
      math.max((travel / velocity * 1000).round(), 1);
  return leading.inMilliseconds / total;
}

/// 两端渐隐的那道遮罩（原版 17% / 35% / 70% / 100% 四段，镜像到右边）。
///
/// [fadeLeft] 为假时左端四段直接用不透明色：起点状态下第一个字不会被那道
/// 「从全透明起步」的过渡带压灰（YG 2026-11-03 指出迷你条最开头几个字看不清）。
/// 真的滚出去过、左端被切了才需要左边渐隐。右端渐隐始终保留 —— 它是
/// 「后面还有字」的提示。
LinearGradient marqueeEdgeGradient({
  required double edgeFraction,
  required bool fadeLeft,
  double? leftFade,
}) {
  final e = edgeFraction.clamp(0.0, 0.5);
  const solid = Color(0xFFFFFFFF);
  // 兼容旧调用：不传 leftFade 时沿用 fadeLeft 的 0/1 全量渐隐。
  final fade = (leftFade ?? (fadeLeft ? 1.0 : 0.0)).clamp(0.0, 1.0);
  Color left(int fadedArgb) =>
      Color.lerp(solid, Color(fadedArgb), fade)!;
  return LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: <Color>[
      left(0x00FFFFFF),
      left(0x2BFFFFFF),
      left(0x59FFFFFF),
      left(0xB3FFFFFF),
      solid,
      solid,
      const Color(0xB3FFFFFF),
      const Color(0x59FFFFFF),
      const Color(0x2BFFFFFF),
      const Color(0x00FFFFFF),
    ],
    stops: <double>[
      0,
      e / 4,
      e / 2,
      e * 0.75,
      e,
      1 - e,
      1 - e * 0.75,
      1 - e / 2,
      1 - e / 4,
      1,
    ],
  );
}

/// 溢出才滚的单行文字。
class MarqueeText extends StatefulWidget {
  const MarqueeText({
    super.key,
    required this.text,
    required this.style,
    this.edgeWidth = 8,
    this.spacing = 22,
    this.enabled = true,
    this.leading = const Duration(seconds: 3),
    this.trailing = const Duration(seconds: 3),
    this.speed,
    this.once = false,
  });

  final String text;
  final TextStyle style;

  /// 两端各留一段渐隐边的宽度（原版迷你条传 8dp）。
  final double edgeWidth;

  /// 滚完一轮后与下一轮之间留的空隙（原版 30 − edgeWidth = 22dp）。
  final double spacing;

  /// 关掉时停在起点。播放页展开途中会关：那会儿这条正在被当成锚点缩放。
  final bool enabled;

  final Duration leading;
  final Duration trailing;

  /// 一轮滚完就停在末尾，不回来重放。
  ///
  /// 标题、歌手是常驻文字，循环播放才对（读完了从头再来）。歌词行一轮就该结束：
  /// 先读开头、滚到能看见结尾、然后停住，直到下一句把它换掉 —— 循环的话每两秒
  /// 回一次位，看着像在抖。
  final bool once;

  /// 滚动速度（dp/s）。null = 按视口宽算（[marqueeVelocity]：`宽 / 13.5`）。
  ///
  /// 标题、歌手这两行长期挂在那儿，慢一点读着舒服。歌词行不是：一句只挂三到
  /// 五秒，默认的 3 秒起跑等待就吃掉大半句，用户看到的是「半句被裁、还不动」
  /// （YG 2026-11-19 截图：迷你条歌词停在「我的周围帮我擦掉」，后面几个字没了）。
  final double? speed;

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText>
    with TickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _progress;
  double _travel = 0;

  /// 上一次量出来的文字宽度 + 它的度量键。
  ///
  /// 为什么要缓存：这条跑马灯挂在迷你条上，播放中 AppState 每 200ms 通知一次，
  /// 每次 build 都跑一遍 `TextPainter.layout()`（等于把整句排版一遍）纯属白烧
  /// CPU。文字、样式、字号缩放、排版方向四样都没变时，宽度必然一样。
  String? _measuredText;
  TextStyle? _measuredStyle;
  TextScaler? _measuredScaler;
  TextDirection? _measuredDirection;
  double _measuredWidth = 0;

  /// 量文字宽：命中缓存直接返回，否则排一次版再记住。
  double _widthOf(
    BuildContext context,
    TextScaler scaler,
    TextDirection direction,
  ) {
    if (_measuredText == widget.text &&
        _measuredStyle == widget.style &&
        _measuredScaler == scaler &&
        _measuredDirection == direction) {
      return _measuredWidth;
    }
    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      maxLines: 1,
      textDirection: direction,
      textScaler: scaler,
    )..layout();
    _measuredText = widget.text;
    _measuredStyle = widget.style;
    _measuredScaler = scaler;
    _measuredDirection = direction;
    _measuredWidth = painter.width;
    return _measuredWidth;
  }

  @override
  void didUpdateWidget(covariant MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 换了文字/样式就整条重来（新歌的标题该从起点读起）。
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _controller?.dispose();
      _controller = null;
      _progress = null;
      _measuredText = null;
      _measuredStyle = null;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  /// 视口宽或文字宽变了就重建时间线 —— 但只在真的要滚的时候建 ticker。
  Animation<double> _timeline({
    required double viewport,
    required double textWidth,
  }) {
    final travel = marqueeTravel(
      textWidth: textWidth,
      viewportWidth: viewport,
      edgeWidth: widget.edgeWidth,
      spacing: widget.spacing,
    );
    // 速度：滚一圈就停的那种（歌词行）按「整段最多 1.6s」定，短句仍以 60dp/s
    // 兜底；循环的那种（标题 / 歌手）沿用原口径。
    final double velocity;
    if (widget.once) {
      // 一句歌词只挂三到五秒：固定 60dp/s 时长句要跑四秒以上才露尾巴，句子早换
      // 了，用户永远看不到后半句（YG 2026-11-22 实拍：迷你条歌词右侧一直缺字）。
      velocity = math.max(travel / 1.6, 60);
    } else if (widget.speed != null && widget.speed! > 0) {
      velocity = widget.speed!;
    } else {
      velocity = marqueeVelocity(viewport);
    }
    final cycle = marqueeCycle(
      travel: travel,
      velocity: velocity,
      leading: widget.leading,
      trailing: widget.trailing,
    );
    final begin = marqueeScrollBegin(
      travel: travel,
      velocity: velocity,
      leading: widget.leading,
      trailing: widget.trailing,
    );
    var controller = _controller;
    // 只在轮次时长「真的」变了才重建时间线（>30% 或原来那轮短得离谱）。
    // 播放中迷你条会被 AppState 每 200ms 通知重建一次，视口宽度带零点几
    // dp 抖动、travel 跟着变几十毫秒 —— 早先按「duration != cycle」判，
    // 于是每一拍都销毁重建控制器，动画永远停在起跑线（2026-11-03 实测：
    // 紧凑态标题一动不动）。文字/样式变了由 didUpdateWidget 直接清掉重来。
    final int cycleMs = cycle.inMilliseconds;
    final int? oldMs = controller?.duration?.inMilliseconds;
    final bool sameTimeline =
        controller != null &&
        oldMs != null &&
        cycleMs > 1000 &&
        (oldMs - cycleMs).abs() <= (cycleMs * 0.3).round();
    if (!sameTimeline) {
      controller?.dispose();
      controller = AnimationController(vsync: this, duration: cycle);
      _controller = controller;
      _travel = travel;
      _progress = CurvedAnimation(
        parent: controller,
        curve: Interval(
          begin,
          1 - widget.trailing.inMilliseconds / cycle.inMilliseconds,
          curve: Curves.linear,
        ),
      );
    }
    _travel = travel;

    if (widget.enabled) {
      if (!controller.isAnimating && !controller.isCompleted) {
        if (widget.once) {
          controller.forward();
        } else {
          controller.repeat();
        }
      }
    } else if (controller.isAnimating) {
      controller.stop();
    }
    return _progress!;
  }

  @override
  Widget build(BuildContext context) {
    final text = Text(
      widget.text,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.clip,
      style: widget.style,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final viewport = box.maxWidth;
        // 量宽必须跟 Text 用同一档字号缩放。裸 TextPainter 的 textScaler 默认是
        // 「不缩放」：系统字号放大到 1.15/1.3 时（本 App 夹到 1.3），画出来的字比
        // 量出来的宽一截，行程按小字算 → 滚到「算出来的尾巴」时真实文字右边还有
        // 一两个字压在视口外被裁掉，而且滚完就停在那儿（YG 2026-11-22 实拍：迷你条
        // 歌词右侧缺半字、看着像被遮挡）。
        final scaler =
            MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling;
        final textWidth = _widthOf(
          context,
          scaler,
          Directionality.of(context),
        );
        if (!marqueeOverflows(
          textWidth: textWidth,
          viewportWidth: viewport,
          edgeWidth: widget.edgeWidth,
        )) {
          // 不溢出：停掉可能还在跑的 ticker，退回普通 Text。
          _controller?.stop();
          return text;
        }
        // 系统「减少动态效果」时停在起点：跑马灯是装饰性运动，不该为它烧
        // ticker，也不该在静态截图里停在半路。保留同一棵 ClipRect/ShaderMask
        // 结构（只把位移钉在 0），避免切换子树让调用方的 text finder 落空。
        final still = Motion.reduced(context);
        if (still) _controller?.stop();
        final timeline = still
            ? const AlwaysStoppedAnimation<double>(0)
            : _timeline(viewport: viewport, textWidth: textWidth);
        return ClipRect(
          child: AnimatedBuilder(
            animation: timeline,
            // child 传进来，文字每帧不重建，只是整体平移（走合成层）。
            child: text,
            builder: (context, child) {
              // 停在起点时左端不留渐隐：那道过渡带从「全透明」起步，第一个字
              // 正好压在它上面，迷你条上看着就是「最开头几个字发灰」（YG
              // 2026-11-03 指出）。只有真的滚出去过、左端被切了才需要渐隐。
              final scrolled = timeline.value > 0.001;
              return ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => _edgeShader(
                  rect,
                  fadeLeft: scrolled,
                  // 首帧 timeline 刚离 0 就把左端整道渐隐拉满，看着像「闪一下」；
                  // 60ms 内线性淡入左渐隐，第一个字平滑地融进边缘。
                  leftFade: (timeline.value / 0.06).clamp(0.0, 1.0),
                ),
                child: Transform.translate(
                  offset: Offset(-_travel * timeline.value, 0),
                  child: child,
                ),
              );
            },
          ),
        );
      },
    );
  }

  /// 两端渐隐（原版 17% / 35% / 70% / 100% 四段，镜像到右边）。
  ///
  /// [fadeLeft] 为假时左端四段直接用不透明色 —— 起点状态下第一个字不会被
  /// 那道「从 0 开始」的过渡带压灰，右端的渐隐保留（它是「后面还有字」的提示）。
  Shader _edgeShader(Rect rect, {
    required bool fadeLeft,
    double leftFade = 1.0,
  }) {
    final e = (widget.edgeWidth / math.max(rect.width, 1)).clamp(0.0, 0.5);
    return marqueeEdgeGradient(
      edgeFraction: e,
      fadeLeft: fadeLeft,
      leftFade: leftFade,
    ).createShader(rect);
  }
}
