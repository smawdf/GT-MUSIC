/// 点阵发光弯月 / 太阳深浅色滑块。
///
/// 完全自绘：与 [IosSwitch] 同宽（64dp）的液态玻璃胶囊轨道 + 主题适配材质
/// + 磨砂滑块 + 11×11 像素点阵弯月/太阳图标。
///
/// - 深色态：深炭黑内凹轨道 + 贴边冷蓝白霓虹辉光弧 + 磨砂暗玻璃滑块 + 发光点阵弯月双星。
/// - 浅色态：读取 [MeiloSkin.segmentTrack] 随封面/预设色自然融合，去掉浅底会发脏的
///   大外溢光晕，改用纯净白液态玻璃滑块 + 跟随 [iosAccent] 的清晰点阵太阳。
library;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../core/meilo_skin.dart';
import '../../core/motion.dart';
import 'kit.dart' show iosAccent;

/// 点阵主题滑块。
///
/// [isDark] 决定轨道位置：`true` = 弯月在左（深色态），`false` = 太阳在右（浅色态）。
class DotMatrixThemeSwitch extends StatefulWidget {
  const DotMatrixThemeSwitch({
    super.key,
    required this.isDark,
    required this.onChanged,
    this.width = 64,
    this.height = 32,
    this.enabled = true,
  });

  final bool isDark;
  final ValueChanged<bool> onChanged;
  final double width;
  final double height;
  final bool enabled;

  @override
  State<DotMatrixThemeSwitch> createState() => _DotMatrixThemeSwitchState();
}

class _DotMatrixThemeSwitchState extends State<DotMatrixThemeSwitch>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _anim;

  bool _dragging = false;
  bool _didDrag = false;
  double _velocity = 0.0;
  DateTime? _lastMoveTime;
  double? _lastDx;

  static const SpringDescription _spring = SpringDescription(
    mass: 1,
    stiffness: 380,
    damping: 26,
  );

  double get _target => widget.isDark ? 0.0 : 1.0;
  double get _progress => _anim.value;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      value: _target,
      duration: Motion.base,
    );
    _anim = _controller.view;
  }

  @override
  void didUpdateWidget(covariant DotMatrixThemeSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _dragging) {
      _dragging = false;
      _didDrag = false;
      _velocity = 0.0;
      _lastMoveTime = null;
      _lastDx = null;
      _animateTo(_target);
      return;
    }
    if (!_dragging && oldWidget.isDark != widget.isDark) {
      _animateTo(_target);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _animateTo(double target) {
    if (Motion.reduced(context)) {
      _controller.stop();
      _controller.value = target;
      return;
    }
    final double velocity = _velocity;
    final SpringSimulation sim = target == 1.0
        ? SpringSimulation(_spring, _controller.value, 1, velocity)
        : SpringSimulation(_spring, _controller.value, 0, velocity);
    _controller.animateWith(sim);
  }

  void _commit(bool wantDark) {
    _velocity = 0.0;
    if (wantDark != widget.isDark) {
      HapticFeedback.selectionClick();
      widget.onChanged(wantDark);
    }
  }

  void _onTap() {
    if (!widget.enabled || _didDrag) return;
    _commit(!widget.isDark);
  }

  void _onDragStart(DragStartDetails details) {
    if (!widget.enabled) return;
    _dragging = true;
    _didDrag = false;
    _controller.stop();
    _velocity = 0.0;
    _lastMoveTime = null;
    _lastDx = null;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    if (details.delta.dx.abs() > 1) _didDrag = true;
    final double travel = _travel();
    if (travel <= 0) return;
    final double next = (_progress + details.delta.dx / travel).clamp(0.0, 1.0);
    final DateTime now = DateTime.now();
    if (_lastMoveTime != null && _lastDx != null) {
      final double dt = now.difference(_lastMoveTime!).inMicroseconds / 1e6;
      if (dt > 0.001) {
        _velocity = (next - _lastDx!) / dt;
      }
    }
    _lastMoveTime = now;
    _lastDx = next;
    _controller.value = next;
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    _didDrag = false;
    final double p = _progress;
    final double projected = p + _velocity * 0.12;
    final bool goRight = projected >= 0.5;
    final double target = goRight ? 1.0 : 0.0;
    _animateTo(target);
    _commit(!goRight);
    _lastMoveTime = null;
    _lastDx = null;
  }

  void _onDragCancel() {
    if (!_dragging) return;
    _dragging = false;
    _didDrag = false;
    _velocity = 0.0;
    _lastMoveTime = null;
    _lastDx = null;
    _animateTo(_target);
  }

  static const double _inset = 2.5;

  double _travel() => widget.width - widget.height;

  @override
  Widget build(BuildContext context) {
    final String label = widget.isDark
        ? '深色模式，点击切换为浅色模式'
        : '浅色模式，点击切换为深色模式';
    final Color accent = iosAccent(context);
    final Color lightTrack = MeiloSkin.segmentTrack(false);
    final Color lightCard = MeiloSkin.card(false);
    final Color darkPage = MeiloSkin.pageTop(true);
    return Semantics(
      button: true,
      toggled: !widget.isDark,
      enabled: widget.enabled,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? _onTap : null,
        onHorizontalDragStart: widget.enabled ? _onDragStart : null,
        onHorizontalDragUpdate: widget.enabled ? _onDragUpdate : null,
        onHorizontalDragEnd: widget.enabled ? _onDragEnd : null,
        onHorizontalDragCancel: widget.enabled ? _onDragCancel : null,
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: AnimatedBuilder(
            animation: _anim,
            builder: (context, _) => CustomPaint(
              painter: _DotMatrixThemePainter(
                t: _progress,
                width: widget.width,
                height: widget.height,
                inset: _inset,
                accent: accent,
                lightTrack: lightTrack,
                lightCard: lightCard,
                darkPage: darkPage,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DotMatrixThemePainter extends CustomPainter {
  _DotMatrixThemePainter({
    required this.t,
    required this.width,
    required this.height,
    required this.inset,
    required this.accent,
    required this.lightTrack,
    required this.lightCard,
    required this.darkPage,
  });

  final double t;
  final double width;
  final double height;
  final double inset;
  final Color accent;
  final Color lightTrack;
  final Color lightCard;
  final Color darkPage;

  static const int _grid = 11;

  Color _lerpColor(Color a, Color b) => Color.lerp(a, b, t)!;

  static Color _withAlpha(Color c, double a) =>
      c.withValues(alpha: (c.a * a).clamp(0.0, 1.0));

  /// 浅色态太阳与细微边缘点缀色：彩色强调色直接沿用整套 App 高亮色；
  /// 中性黑/灰主题时自动回落精致暖金色，保证白滑块上的点阵太阳清晰可辨。
  Color get _sunAccent {
    final HSLColor hsl = HSLColor.fromColor(accent);
    if (hsl.saturation < 0.18 || hsl.lightness > 0.82) {
      return const Color(0xFFE08A1A);
    }
    return accent;
  }

  /// 深色态左侧霓虹主色：保留参考图标志性冰蓝白，彩色主题时仅轻混 14% 呼应封面。
  Color get _moonGlowHue {
    final HSLColor hsl = HSLColor.fromColor(accent);
    const Color iceBlue = Color(0xFF7CB4FF);
    if (hsl.saturation < 0.18 || hsl.lightness > 0.85 || hsl.lightness < 0.18) {
      return iceBlue;
    }
    return Color.lerp(iceBlue, accent, 0.14)!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final double w = width;
    final double h = height;
    // 与 IosSwitch 一致的全圆角胶囊轮廓，纵向对齐同一视觉家族。
    final double radius = h * 0.5;
    final Rect track = Rect.fromLTWH(0, 0, w, h);
    final RRect trackRRect = RRect.fromRectAndRadius(track, Radius.circular(radius));

    // a) 胶囊轨道：
    //    深色态 = 深炭黑轻混深色页底；
    //    浅色态 = 直接沿用 MeiloSkin.segmentTrack(false) 半透明主题色（与 IosSwitch 同源），
    //    再加极淡顶缘微阴影，彻底消除与暖粉/彩色封面页底的串色感。
    final Color darkStart = Color.lerp(const Color(0xFF080A10), darkPage, 0.24)!;
    final Color darkEnd = Color.lerp(const Color(0xFF141824), darkPage, 0.24)!;
    final Color lightTop = Color.alphaBlend(
      const Color(0x0A000000),
      lightTrack,
    );
    final Color lightBottom = lightTrack;
    final Color trackStart = _lerpColor(darkStart, lightTop);
    final Color trackEnd = _lerpColor(darkEnd, lightBottom);

    // b) 深色态局部霓虹外溢光晕（浅色态平滑淡出为 0，绝不在浅纸面上留下灰黄脏边）。
    final double darkGlowFactor = (1.0 - t).clamp(0.0, 1.0);
    if (darkGlowFactor > 0.01) {
      _drawDarkGlowArc(canvas, track, trackRRect, darkGlowFactor);
    }

    canvas.drawRRect(
      trackRRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[trackStart, trackEnd],
        ).createShader(track),
    );

    // 轨道极细轮廓边线：深色态微冷白，浅色态柔和半透白/极淡底边，不显脏灰。
    canvas.drawRRect(
      trackRRect.deflate(0.35),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = _lerpColor(
          const Color(0x22FFFFFF),
          _withAlpha(_sunAccent, 0.16),
        ),
    );

    // 贴合活动侧轨道边缘的锐利亮芯：
    // 深色态为参考图同款冰蓝白弧线；浅色态收敛成一道极轻、极干净的主题色高光边。
    _drawEdgeCore(canvas, track, trackRRect);

    // c) 滑块：
    //    尺寸紧贴胶囊内槽（h - inset*2），圆角同心呼应胶囊曲线，
    //    深色态为磨砂暗玻璃方圆，浅色态为与返回钮、IosSwitch 一致的纯净白液态玻璃。
    final double thumbSize = h - inset * 2;
    final double travel = w - thumbSize - inset * 2;
    final double left = inset + travel * t;
    final Rect thumbRect = Rect.fromLTWH(left, inset, thumbSize, thumbSize);
    final RRect thumb = RRect.fromRectAndRadius(
      thumbRect,
      Radius.circular(thumbSize * 0.42),
    );

    // 滑块投影：浅色态严格对齐 IosSwitch（11% 黑 + 3.5 柔化 + 1dp 下移），干净利落。
    canvas.drawRRect(
      thumb.shift(const Offset(0, 1.0)),
      Paint()
        ..color = _lerpColor(const Color(0x6E000000), const Color(0x1C000000))
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.2),
    );

    final Color lightThumbOpposite = Color.lerp(Colors.white, lightCard, 0.55)!;
    final Color thumbLightSide = _lerpColor(
      const Color(0xFF424E66),
      Colors.white,
    );
    final Color thumbMid = _lerpColor(
      const Color(0xFF1F2534),
      Colors.white,
    );
    final Color thumbShadowSide = _lerpColor(
      const Color(0xFF131722),
      lightThumbOpposite,
    );
    final Alignment glowOriginAlign = Alignment.lerp(
      const Alignment(-0.95, 0.12),
      const Alignment(0.95, -0.35),
      t,
    )!;
    final Alignment oppositeAlign = Alignment.lerp(
      const Alignment(0.95, -0.22),
      const Alignment(-0.95, 0.45),
      t,
    )!;

    canvas.drawRRect(
      thumb,
      Paint()
        ..shader = LinearGradient(
          begin: glowOriginAlign,
          end: oppositeAlign,
          stops: const <double>[0.0, 0.45, 1.0],
          colors: <Color>[thumbLightSide, thumbMid, thumbShadowSide],
        ).createShader(thumbRect),
    );

    // 仅在深色态叠加左侧冰蓝玻璃透光晕，让滑块边缘呈现通透霓虹折射感；浅色态保持纯净白透。
    if (darkGlowFactor > 0.01) {
      canvas.save();
      canvas.clipRRect(thumb);
      final Offset innerGlowCenter = Offset(
        thumbRect.left + thumbSize * t,
        thumbRect.top + thumbSize * 0.56,
      );
      canvas.drawRect(
        thumbRect,
        Paint()
          ..shader = RadialGradient(
            center: Alignment(
              (innerGlowCenter.dx - thumbRect.center.dx) / (thumbSize * 0.5),
              (innerGlowCenter.dy - thumbRect.center.dy) / (thumbSize * 0.5),
            ),
            radius: 0.90,
            colors: <Color>[
              _withAlpha(_moonGlowHue, 0.42 * darkGlowFactor),
              _withAlpha(_moonGlowHue, 0.12 * darkGlowFactor),
              const Color(0x00000000),
            ],
            stops: const <double>[0.0, 0.48, 1.0],
          ).createShader(thumbRect),
      );
      canvas.restore();
    }

    // 滑块沿轮廓的高光发丝描边（不切角、不泛黄）。
    canvas.drawRRect(
      thumb.deflate(0.45),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..shader = LinearGradient(
          begin: glowOriginAlign,
          end: oppositeAlign,
          stops: const <double>[0.0, 0.50, 1.0],
          colors: <Color>[
            _lerpColor(const Color(0xEEF2F7FF), const Color(0xFFFFFFFF)),
            _lerpColor(const Color(0x4CB8D0FF), const Color(0x88FFFFFF)),
            _lerpColor(
              const Color(0x22FFFFFF),
              _withAlpha(_sunAccent, 0.16),
            ),
          ],
        ).createShader(thumbRect),
    );

    // d) 11×11 像素点阵：弯月+暗格+双星 ↔ 主题色点阵太阳，按列错峰变形。
    _drawDots(canvas, thumbRect);
  }

  /// 局部发光弧的径向渐变着色器：圆心紧跟滑块外缘（左→右），只点亮活动侧弧段。
  Shader _rimGlowShader(
    Rect track, {
    required Color peak,
    required Color mid,
  }) {
    final double h = track.height;
    final double cx = track.left + h * 0.14 + (track.width - h * 0.28) * t;
    final double cy = track.top + h * 0.58;
    final double r = h * 0.74;
    return RadialGradient(
      center: Alignment(
        ((cx - track.center.dx) / (track.width * 0.5)).clamp(-1.2, 1.2),
        ((cy - track.center.dy) / (track.height * 0.5)).clamp(-1.2, 1.2),
      ),
      radius: r / (track.width * 0.5),
      colors: <Color>[peak, mid, const Color(0x00000000)],
      stops: const <double>[0.0, 0.55, 1.0],
    ).createShader(track);
  }

  void _drawDarkGlowArc(
    Canvas canvas,
    Rect track,
    RRect trackRRect,
    double strength,
  ) {
    final Color outerColor = _withAlpha(_moonGlowHue, 0.52 * strength);
    final Color midColor = _withAlpha(
      Color.lerp(_moonGlowHue, Colors.white, 0.35)!,
      0.78 * strength,
    );
    final Paint outerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.6
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.6)
      ..shader = _rimGlowShader(
        track,
        peak: outerColor,
        mid: _withAlpha(outerColor, 0.42),
      );
    canvas.drawRRect(trackRRect.inflate(0.8), outerPaint);

    final Paint midPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.0)
      ..shader = _rimGlowShader(
        track,
        peak: midColor,
        mid: _withAlpha(midColor, 0.32),
      );
    canvas.drawRRect(trackRRect.inflate(0.2), midPaint);
  }

  void _drawEdgeCore(Canvas canvas, Rect track, RRect trackRRect) {
    final Color coreColor = _lerpColor(
      const Color(0xF2F5FAFF),
      _withAlpha(_sunAccent, 0.42),
    );
    final Color coreMid = _lerpColor(
      _withAlpha(_moonGlowHue, 0.65),
      _withAlpha(_sunAccent, 0.14),
    );
    final Paint corePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25 - 0.35 * t
      ..shader = _rimGlowShader(track, peak: coreColor, mid: coreMid);
    canvas.drawRRect(trackRRect.deflate(0.35), corePaint);
  }

  // 11×11 点阵画布：
  //   '#' = 亮起像素
  //   '.' = 弯月暗部棋盘格未点亮像素（还原参考图缺口暗格）
  //   '*' = 弯月右上角点阵星（单点 + 十字星）
  //   ' ' = 透明空白
  static const List<String> _moonPattern = <String>[
    '       *   ',
    '   ### . * ',
    '  ####. * *',
    ' #####.. * ',
    ' ####...   ',
    ' ####..  * ',
    ' #####..   ',
    ' #######   ',
    '  #######  ',
    '   #####   ',
    '           ',
  ];

  static const List<String> _sunPattern = <String>[
    '     #     ',
    '  #  #  #  ',
    '   . # .   ',
    '    ###    ',
    '   #####   ',
    '## ##### ##',
    '   #####   ',
    '    ###    ',
    '   . # .   ',
    '  #  #  #  ',
    '     #     ',
  ];

  void _drawDots(Canvas canvas, Rect thumbRect) {
    final double size = thumbRect.width;
    final double margin = size * 0.14;
    final double inner = size - margin * 2;
    final double step = inner / _grid;
    final double dotSize = step * 0.76;
    final double half = dotSize * 0.5;
    final Radius dotRadius = Radius.circular((dotSize * 0.24).clamp(0.35, 1.2));
    final Color sunAccent = _sunAccent;

    for (int row = 0; row < _grid; row++) {
      for (int col = 0; col < _grid; col++) {
        // 按列错峰变形：滑块移动时像素呈波浪过渡。
        final double stagger = (col / (_grid - 1)) * 0.30;
        final double localT = ((t - stagger) / 0.70).clamp(0.0, 1.0);

        final String mCell = _moonPattern[row][col];
        final String sCell = _sunPattern[row][col];
        final bool moonLit = mCell == '#' || mCell == '*';
        final bool moonStar = mCell == '*';
        final bool moonDim = mCell == '.';
        final bool sunLit = sCell == '#';
        final bool sunDim = sCell == '.';

        // 暗部棋盘未点亮底格（弯月缺口处呈微弱灰点阵，参考图标志性细节）。
        final double dimMoonAlpha = moonDim && ((row + col).isEven)
            ? 0.22 * (1.0 - localT)
            : 0.0;
        final double dimSunAlpha = sunDim ? 0.16 * localT : 0.0;
        final double dimAlpha = (dimMoonAlpha + dimSunAlpha).clamp(0.0, 1.0);

        final double cx = thumbRect.left + margin + (col + 0.5) * step;
        final double cy = thumbRect.top + margin + (row + 0.5) * step;
        final Offset center = Offset(cx, cy);

        if (dimAlpha > 0.01) {
          final Color dimColor = Color.lerp(
            const Color(0xFFFFFFFF),
            sunAccent,
            localT,
          )!;
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(center: center, width: dotSize, height: dotSize),
              dotRadius,
            ),
            Paint()..color = dimColor.withValues(alpha: dimAlpha),
          );
        }

        // 亮起像素强度：两端重合点保持常亮，不再中途熄灭。
        final double moonWeight = moonLit ? (moonStar ? 0.78 : 1.0) : 0.0;
        final double sunWeight = sunLit ? 1.0 : 0.0;
        final double intensity =
            moonWeight * (1.0 - localT) + sunWeight * localT;

        if (intensity > 0.02) {
          final Color moonColor = moonStar
              ? const Color(0xFFDCEBFF)
              : const Color(0xFFFFFFFF);
          final Color color = Color.lerp(moonColor, sunAccent, localT)!;
          final double s = 0.74 + 0.26 * intensity;
          final double r = half * s;
          final RRect pixel = RRect.fromRectAndRadius(
            Rect.fromCenter(center: center, width: r * 2, height: r * 2),
            dotRadius,
          );
          // 像素微光：深色态保持 LED 自发光感，浅色态收敛为极轻柔光避免在白滑块上显脏。
          final double glowAlpha =
              (0.36 * (1.0 - localT) + 0.10 * localT) * intensity;
          if (intensity > 0.55 && glowAlpha > 0.02) {
            canvas.drawRRect(
              pixel,
              Paint()
                ..color = color.withValues(alpha: glowAlpha)
                ..maskFilter = MaskFilter.blur(BlurStyle.normal, dotSize * 0.6),
            );
          }
          canvas.drawRRect(
            pixel,
            Paint()..color = color.withValues(alpha: intensity.clamp(0.0, 1.0)),
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotMatrixThemePainter oldDelegate) =>
      oldDelegate.t != t ||
      oldDelegate.width != width ||
      oldDelegate.height != height ||
      oldDelegate.inset != inset ||
      oldDelegate.accent != accent ||
      oldDelegate.lightTrack != lightTrack ||
      oldDelegate.lightCard != lightCard ||
      oldDelegate.darkPage != darkPage;
}
