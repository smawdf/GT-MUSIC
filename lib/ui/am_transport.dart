/// Apple Music 运输键的三个原语：播放/暂停字形的形变、上一首/下一首的三
/// 三角连击、以及带 10% 白色按下洗色的命中区。
///
/// 为什么要自绘而不是用 Material 图标：Material 的 `play_arrow_rounded` 是
/// 一个细长三角、`pause_rounded` 是两根瘦长条，和 SF Symbols 的 `play.fill`
/// /`pause.fill` 不是同一个字形 —— 摆在同一行里，间距、视觉重量、重心都对
/// 不上。SF 的符号字体（glasmio 的 SfSymbols.ttf）不在本仓库里，取不到矢量
/// 轮廓，所以按 MeiloX 的比例常数近似：
///
///   * `play.fill` 墨迹 宽 0.635 / 高 0.720，圆角 0.105，整体右移 0.045
///     （源码 `AppleMusicPlayPauseIcon` 里 `offset(x = 2.dp)`，44dp 图标即
///     0.045 —— 这是光学校正，不是随手加的）；
///   * `pause.fill` 两根竖条 宽 0.238 / 高 0.665，间隙 0.125，圆角 0.048；
///   * 上一首/下一首是三个 `play.fill` 三角形，单个字形边长 24.75/44，
///     水平行程 19.32/44，靠位移/缩放/透明度做「进—移—出」三段。
///
/// 动画曲线与时长照抄 `AppleMusicPlaybackMotion.kt`，不在本地调参：
/// 播放/暂停 60ms 缩到 0.3 + 220ms 回弹，旧字形 80ms 淡出、新字形 20ms
/// 后从 50% 亮度升起；连击 520ms 走完 12 帧采样表再回到静止帧。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/motion.dart';

/// 字形几何（数值 = 相对图标边长 `size` 的比例）。
///
/// 全部集中在这里：换字体/调胖瘦只改这一组数，三个原语一起跟着变。
abstract final class AmGlyph {
  /// `play.fill` 墨迹宽度。
  static const double playInkWidth = 0.635;

  /// `play.fill` 墨迹高度。
  static const double playInkHeight = 0.720;

  /// `play.fill` 三个角的圆角半径（按短边）。
  static const double playRadius = 0.105;

  /// `play.fill` 的水平光学校正（向右）。
  static const double playShiftX = 0.045;

  /// `pause.fill` 单根竖条宽度。
  static const double pauseBarWidth = 0.238;

  /// `pause.fill` 竖条高度。
  static const double pauseBarHeight = 0.665;

  /// `pause.fill` 两根竖条的间隙。
  static const double pauseGap = 0.125;

  /// `pause.fill` 竖条圆角。
  static const double pauseRadius = 0.048;

  /// 上一首/下一首里单个三角形的字形边长（24.75 / 44）。
  static const double skipInk = 24.75 / 44;

  /// 上一首/下一首里三角形的水平行程（19.32 / 44）。
  static const double skipTravel = 19.32 / 44;

  /// 连击动画总时长。
  static const int skipDurationMs = 520;

  /// 按下洗色的强度（白色 18%：iOS 18/26 更清晰的圆形水洗高光）。
  static const double pressWashAlpha = 0.18;

  /// 按下时整颗键的轻微缩压（Apple Music 的 0.88 反馈）。
  static const double pressScale = 0.88;

  /// 按下耗时。
  static const int pressInMs = 40;

  /// 抬起回弹耗时（比按下慢得多，点一下就闪的效果看不见）。
  static const int pressOutMs = 300;

  /// 不可用时的整体透明度。
  static const double disabledAlpha = 0.32;

  /// 播放/暂停形变总时长（60 + 220 + 余量）。
  static const int morphMs = 300;
}

/// 带圆角的三角形 —— `play.fill` 的近似轮廓。
///
/// 三个顶点各切掉 `r` 并用二次贝塞尔连回去：SF 的三角是「几乎直边 + 极小
/// 圆角」，直接 `Path.lineTo` 画出来的尖角在小尺寸下会显得毛，圆角大了又会
/// 变成胖箭头，所以半径取 0.105×边长。
Path amRoundedTriangle(Offset a, Offset b, Offset c, double r) {
  final pts = <Offset>[a, b, c];
  final path = Path();
  for (var i = 0; i < 3; i++) {
    final cur = pts[i];
    final prev = pts[(i + 2) % 3];
    final next = pts[(i + 1) % 3];
    final v1 = prev - cur;
    final v2 = next - cur;
    final l1 = v1.distance;
    final l2 = v2.distance;
    if (l1 == 0 || l2 == 0) continue;
    final start = cur + v1 * (math.min(r, l1 / 2) / l1);
    final end = cur + v2 * (math.min(r, l2 / 2) / l2);
    if (i == 0) {
      path.moveTo(start.dx, start.dy);
    } else {
      path.lineTo(start.dx, start.dy);
    }
    path.quadraticBezierTo(cur.dx, cur.dy, end.dx, end.dy);
  }
  path.close();
  return path;
}

/// 在 (0,0)-(box,box) 的局部坐标里画一个 `play.fill`。
Path amPlayGlyph(double box) {
  final w = box * AmGlyph.playInkWidth;
  final h = box * AmGlyph.playInkHeight;
  final dx = (box - w) / 2 + box * AmGlyph.playShiftX;
  final dy = (box - h) / 2;
  return amRoundedTriangle(
    Offset(dx, dy),
    Offset(dx + w, dy + h / 2),
    Offset(dx, dy + h),
    box * AmGlyph.playRadius,
  );
}

/// 在 (0,0)-(box,box) 的局部坐标里画一对 `pause.fill` 竖条。
void amPaintPause(Canvas canvas, double box, Paint paint) {
  final w = box * AmGlyph.pauseBarWidth;
  final h = box * AmGlyph.pauseBarHeight;
  final gap = box * AmGlyph.pauseGap;
  final radius = Radius.circular(box * AmGlyph.pauseRadius);
  final left = (box - (w * 2 + gap)) / 2;
  final top = (box - h) / 2;
  canvas.drawRRect(
    RRect.fromLTRBR(left, top, left + w, top + h, radius),
    paint,
  );
  canvas.drawRRect(
    RRect.fromLTRBR(left + w + gap, top, left + w + gap + w, top + h, radius),
    paint,
  );
}

/// 一条静态字形（播放或暂停），不带动画。用于迷你条这种不需要形变的场合。
class AmGlyphIcon extends StatelessWidget {
  const AmGlyphIcon({
    super.key,
    required this.playing,
    required this.size,
    required this.color,
  });

  final bool playing;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _PlayPausePainter(playing: playing, color: color),
      ),
    );
  }
}

class _PlayPausePainter extends CustomPainter {
  _PlayPausePainter({required this.playing, required this.color});

  final bool playing;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final box = math.min(size.width, size.height);
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    if (playing) {
      amPaintPause(canvas, box, paint);
    } else {
      canvas.drawPath(amPlayGlyph(box), paint);
    }
  }

  @override
  bool shouldRepaint(_PlayPausePainter old) =>
      old.playing != playing || old.color != color;
}

/// 播放/暂停键：切换时旧字形淡出、新字形收缩后回弹（Apple Music 的做法）。
///
/// 两个字形在 60ms 内**同时**存在 —— 源码注释写着「incoming shape appears
/// during contraction」，只交叉淡化会看成「一个字变模糊」，必须叠加缩放才像
/// 一次呼吸。
class AppleMusicPlayPauseIcon extends StatefulWidget {
  const AppleMusicPlayPauseIcon({
    super.key,
    required this.playing,
    required this.color,
    this.size = 44,
    this.playSize,
    this.pauseSize,
  });

  final bool playing;
  final Color color;

  /// 默认边长。迷你条要两档（play 16 / pause 18）。
  final double size;

  /// 播放字形边长，缺省用 [size]。
  final double? playSize;

  /// 暂停字形边长，缺省用 [size]。
  final double? pauseSize;

  @override
  State<AppleMusicPlayPauseIcon> createState() =>
      _AppleMusicPlayPauseIconState();
}

class _AppleMusicPlayPauseIconState extends State<AppleMusicPlayPauseIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: AmGlyph.morphMs),
  );
  late bool _from = widget.playing;

  @override
  void didUpdateWidget(AppleMusicPlayPauseIcon old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing) {
      _from = old.playing;
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  static double _easeOutQuad(double t) {
    final x = 1 - t.clamp(0.0, 1.0);
    return 1 - x * x;
  }

  @override
  Widget build(BuildContext context) {
    final playSize = widget.playSize ?? widget.size;
    final pauseSize = widget.pauseSize ?? widget.size;
    final box = math.max(playSize, pauseSize);
    return SizedBox(
      width: box,
      height: box,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          Widget glyph(bool playing, double alpha, double scale) {
            final side = playing ? pauseSize : playSize;
            return Opacity(
              opacity: alpha.clamp(0.0, 1.0),
              child: Transform.scale(
                scale: scale,
                child: SizedBox(
                  width: box,
                  height: box,
                  child: Center(
                    child: CustomPaint(
                      size: Size.square(side),
                      painter: _PlayPausePainter(
                        playing: playing,
                        color: widget.color,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }

          // 静止：只画当前那个字形，与静态图标逐像素一致。
          if (!_c.isAnimating) {
            return glyph(widget.playing, 1, 1);
          }

          final ms = _c.value * AmGlyph.morphMs;
          final double scale;
          if (ms < 60) {
            scale = 1 + (0.3 - 1) * _easeOutQuad(ms / 60);
          } else if (ms < 280) {
            scale = 0.3 + (1 - 0.3) * _easeOutQuad((ms - 60) / 220);
          } else {
            scale = 1;
          }
          final incoming = ms < 20
              ? 0.0
              : ms < 80
              ? (ms - 20) / 60 * 0.5
              : (0.5 + (ms - 80) / 220 * 0.5).clamp(0.5, 1.0);
          final outgoing = ms < 80 ? 1 - ms / 80 : 0.0;

          return Stack(
            alignment: Alignment.center,
            children: [
              if (outgoing > 0.001) glyph(_from, outgoing, scale),
              glyph(widget.playing, incoming, scale),
            ],
          );
        },
      ),
    );
  }
}

/// 连击动画的一帧：三个三角形的 (位置, 缩放, 透明度)。
///
/// 位置是「以字形中心为 0、行程为 ±0.5」的相对量，直接照抄
/// `AppleMusicSkipSamples`，不要在本地重新拟合 —— 这一段是弹簧回弹，
/// 曲线形状比数值精确度更要命。
class _SkipPose {
  const _SkipPose(this.pos, this.scale, this.alpha);

  final double pos;
  final double scale;
  final double alpha;

  static _SkipPose lerp(_SkipPose a, _SkipPose b, double t) => _SkipPose(
    a.pos + (b.pos - a.pos) * t,
    a.scale + (b.scale - a.scale) * t,
    a.alpha + (b.alpha - a.alpha) * t,
  );
}

class _SkipFrame {
  const _SkipFrame(this.ms, this.entering, this.moving, this.exiting);

  final int ms;
  final _SkipPose entering;
  final _SkipPose moving;
  final _SkipPose exiting;
}

const _skipFrames = <_SkipFrame>[
  _SkipFrame(
    0,
    _SkipPose(-0.500, 0.000, 0.00),
    _SkipPose(0.000, 1.000, 1.00),
    _SkipPose(1.000, 1.000, 1.00),
  ),
  _SkipFrame(
    20,
    _SkipPose(-0.492, 0.100, 0.28),
    _SkipPose(0.111, 1.000, 1.00),
    _SkipPose(1.063, 0.625, 0.61),
  ),
  _SkipFrame(
    40,
    _SkipPose(-0.428, 0.200, 0.42),
    _SkipPose(0.196, 0.975, 1.00),
    _SkipPose(1.126, 0.475, 0.44),
  ),
  _SkipFrame(
    60,
    _SkipPose(-0.285, 0.375, 0.66),
    _SkipPose(0.393, 0.925, 1.00),
    _SkipPose(1.265, 0.225, 0.21),
  ),
  _SkipFrame(
    80,
    _SkipPose(-0.219, 0.450, 0.78),
    _SkipPose(0.478, 0.900, 1.00),
    _SkipPose(1.326, 0.125, 0.14),
  ),
  _SkipFrame(
    100,
    _SkipPose(-0.154, 0.525, 0.84),
    _SkipPose(0.561, 0.900, 1.00),
    _SkipPose(1.360, 0.000, 0.00),
  ),
  _SkipFrame(
    120,
    _SkipPose(-0.154, 0.525, 0.84),
    _SkipPose(0.561, 0.900, 1.00),
    _SkipPose(1.360, 0.000, 0.00),
  ),
  _SkipFrame(
    160,
    _SkipPose(-0.026, 0.725, 0.95),
    _SkipPose(0.771, 0.875, 1.00),
    _SkipPose(1.360, 0.000, 0.00),
  ),
  _SkipFrame(
    200,
    _SkipPose(0.049, 0.875, 0.99),
    _SkipPose(0.922, 0.900, 1.00),
    _SkipPose(1.360, 0.000, 0.00),
  ),
  _SkipFrame(
    260,
    _SkipPose(0.069, 1.000, 1.00),
    _SkipPose(1.031, 0.950, 1.00),
    _SkipPose(1.360, 0.000, 0.00),
  ),
  _SkipFrame(
    320,
    _SkipPose(0.056, 1.000, 1.00),
    _SkipPose(1.043, 0.975, 1.00),
    _SkipPose(1.360, 0.000, 0.00),
  ),
  _SkipFrame(
    420,
    _SkipPose(0.014, 1.000, 1.00),
    _SkipPose(1.028, 1.000, 1.00),
    _SkipPose(1.360, 0.000, 0.00),
  ),
  // 收尾回到静止帧：源码走完一个 travel 就 `travel % 1f` 归零，静止图标的
  // 两个三角形本来就是 (0,1) 两个位置。
  _SkipFrame(
    520,
    _SkipPose(-0.500, 0.000, 0.00),
    _SkipPose(0.000, 1.000, 1.00),
    _SkipPose(1.000, 1.000, 1.00),
  ),
];

class _SkipPainter extends CustomPainter {
  _SkipPainter({required this.t, required this.forward, required this.color});

  final double t;
  final bool forward;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final box = math.min(size.width, size.height);
    final ms = t * AmGlyph.skipDurationMs;
    var i = 0;
    while (i + 1 < _skipFrames.length && _skipFrames[i + 1].ms <= ms) {
      i++;
    }
    final a = _skipFrames[i];
    final b = _skipFrames[math.min(i + 1, _skipFrames.length - 1)];
    final span = (b.ms - a.ms).clamp(1, 1 << 30);
    final u = ((ms - a.ms) / span).clamp(0.0, 1.0);

    final poses = <_SkipPose>[
      _SkipPose.lerp(a.entering, b.entering, u),
      _SkipPose.lerp(a.moving, b.moving, u),
      _SkipPose.lerp(a.exiting, b.exiting, u),
    ];

    canvas.save();
    // 上一首 = 整个图形水平镜像（源码 `graphicsLayer { scaleX = -1f }`）。
    if (!forward) {
      canvas.translate(box, 0);
      canvas.scale(-1, 1);
    }
    final travel = box * AmGlyph.skipTravel;
    for (final pose in poses) {
      if (pose.alpha <= 0.004 || pose.scale <= 0.004) continue;
      final side = box * AmGlyph.skipInk * pose.scale;
      final cx = box / 2 + (pose.pos - 0.5) * travel;
      canvas.save();
      canvas.translate(cx - side / 2, box / 2 - side / 2);
      canvas.drawPath(
        amPlayGlyph(side),
        Paint()
          ..color = color.withValues(alpha: color.a * pose.alpha)
          ..isAntiAlias = true,
      );
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SkipPainter old) =>
      old.t != t || old.forward != forward || old.color != color;
}

/// 通用的运输键命中区：64dp（迷你条 40dp）可点范围 + 10% 白色按下洗色。
///
/// 洗色进出不对称是故意的：按下 40ms 就走满，抬起用 300ms 慢慢退 ——
/// 这样极短的一次点击也能看见压痕，而松手后的余韵不会拖成一块污渍。
class AppleMusicTransportButton extends StatefulWidget {
  const AppleMusicTransportButton({
    super.key,
    required this.child,
    this.onPressed,
    this.enabled = true,
    this.targetSize = 64,
    this.semanticLabel,
    this.onLongPress,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final bool enabled;
  final double targetSize;
  final String? semanticLabel;

  /// 可选长按动作。命中区同一颗，长按胜出时不再发 [onPressed]（手势竞技场语义）。
  final VoidCallback? onLongPress;

  @override
  State<AppleMusicTransportButton> createState() =>
      _AppleMusicTransportButtonState();
}

class _AppleMusicTransportButtonState extends State<AppleMusicTransportButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: AmGlyph.pressInMs),
  );

  bool get _live => widget.enabled && widget.onPressed != null;

  void _down() {
    if (!_live) return;
    HapticFeedback.lightImpact();
    _wash.duration = const Duration(milliseconds: AmGlyph.pressInMs);
    _wash.forward();
  }

  void _up() {
    if (!_live) return;
    _wash.duration = const Duration(milliseconds: AmGlyph.pressOutMs);
    _wash.reverse();
  }

  @override
  void didUpdateWidget(covariant AppleMusicTransportButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 按钮在按压/长按过程中被禁用（或长按回调被移除）时，绝不能把按下态留在
    // 屏幕上：手势可能不再送来 onTapUp/onTapCancel，_wash 会永远停在 forward
    // 的终点。这里立即收尾、退回静止态；_down/_up/onLongPress 也已按 _live
    // 拦截，禁用期间不会再触发长按或重新点亮。
    final wasLive = oldWidget.enabled && oldWidget.onPressed != null;
    final lostLongPress = oldWidget.onLongPress != null && widget.onLongPress == null;
    if ((wasLive && !_live) || lostLongPress) {
      _wash.stop();
      _wash.duration = const Duration(milliseconds: AmGlyph.pressOutMs);
      _wash.value = 0;
    }
  }

  @override
  void dispose() {
    _wash.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.targetSize;
    return Semantics(
      button: true,
      enabled: _live,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _down(),
        // 禁用态绝不触发长按：命中区还在，但回调必须置空，否则置灰的快退/
        // 快进键长按仍会真的跳进度。用 _live 同时挡 enabled 与 onPressed 缺失。
        onLongPress: (!_live || widget.onLongPress == null) ? null : () {
          // 长按是另一件事（快退/快进），不该同时留下按下的洗色。
          _up();
          widget.onLongPress!.call();
        },
        onTapUp: (_) {
          // 置灰时手势照样会被识别（命中区还在），所以这里必须自己挡一道：
          // 否则「下一首」画成半透明、字面不可用，点下去却真的换了歌。
          if (!_live) return;
          _up();
          widget.onPressed?.call();
        },
        onTapCancel: _up,
        child: SizedBox(
          width: size,
          height: size,
          child: AnimatedBuilder(
            animation: _wash,
            builder: (context, _) {
              // 按下到 0.88、抬起慢慢弹回 1.0；减少动态效果时保持 1.0。
              // 缩放套在内容上，命中区（SizedBox）本身不缩，手指目标不变。
              final scale = Motion.reduced(context)
                  ? 1.0
                  : 1 + (AmGlyph.pressScale - 1) * _wash.value;
              return Transform.scale(
                scale: scale,
                child: Stack(
                  key: const ValueKey<String>('transport-press-probe'),
                  alignment: Alignment.center,
                  children: [
                    IgnorePointer(
                      child: Container(
                        width: size * 0.72,
                        height: size * 0.72,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withValues(
                            alpha: AmGlyph.pressWashAlpha * _wash.value,
                          ),
                        ),
                      ),
                    ),
                    Opacity(
                      opacity: _live ? 1 : AmGlyph.disabledAlpha,
                      child: widget.child,
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 上一首/下一首：三个三角形连击 + 命中区。
class AppleMusicSkipButton extends StatefulWidget {
  const AppleMusicSkipButton({
    super.key,
    required this.forward,
    required this.onPressed,
    required this.color,
    this.enabled = true,
    this.targetSize = 64,
    this.iconSize = 44,
    this.semanticLabel,
    this.onLongPress,
  });

  final bool forward;
  final VoidCallback onPressed;
  final Color color;
  final bool enabled;
  final double targetSize;
  final double iconSize;
  final String? semanticLabel;

  /// 长按这段传输键做「相对快退 / 快进」（听书场景：上一首 −15s、下一首 +30s）。
  ///
  /// 不传时长按被 GestureDetector 吞掉、不触发 [onPressed] —— 语义上「按住了」
  /// 就不是切歌，避免用户快进时误换集。传了才挂手势，旧调用逐像素不变。
  final VoidCallback? onLongPress;

  @override
  State<AppleMusicSkipButton> createState() => _AppleMusicSkipButtonState();
}

class _AppleMusicSkipButtonState extends State<AppleMusicSkipButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: AmGlyph.skipDurationMs),
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _fire() {
    widget.onPressed();
    _c.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return AppleMusicTransportButton(
      targetSize: widget.targetSize,
      enabled: widget.enabled,
      semanticLabel: widget.semanticLabel,
      onPressed: _fire,
      onLongPress: widget.onLongPress,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => CustomPaint(
          size: Size.square(widget.iconSize),
          painter: _SkipPainter(
            t: _c.value,
            forward: widget.forward,
            color: widget.color,
          ),
        ),
      ),
    );
  }
}
