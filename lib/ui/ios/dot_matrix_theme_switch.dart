/// 点阵发光弯月 / 太阳深浅色滑块。
///
/// 完全自绘：内凹胶囊轨道 + 霓虹辉光弧 + 磨砂方圆滑块 + 11×11 像素点阵图标。
library;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../core/motion.dart';

/// 点阵主题滑块。
///
/// [isDark] 决定轨道位置：`true` = 弯月在左（深色态），`false` = 太阳在右（浅色态）。
class DotMatrixThemeSwitch extends StatefulWidget {
  const DotMatrixThemeSwitch({
    super.key,
    required this.isDark,
    required this.onChanged,
    this.width = 86,
    this.height = 44,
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
    final double p = _progress;
    final double projected = p + _velocity * 0.12;
    final bool goRight = projected >= 0.5;
    final double target = goRight ? 1.0 : 0.0;
    _animateTo(target);
    _commit(!goRight);
    _lastMoveTime = null;
    _lastDx = null;
  }

  double _travel() => widget.width - (widget.height - 6) - 6;

  @override
  Widget build(BuildContext context) {
    final String label = widget.isDark
        ? '深色模式，点击切换为浅色模式'
        : '浅色模式，点击切换为深色模式';
    return Semantics(
      button: true,
      toggled: !widget.isDark,
      enabled: widget.enabled,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? _onTap : null,
        onHorizontalDragStart: _onDragStart,
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: _onDragEnd,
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
  });

  final double t;
  final double width;
  final double height;

  static const int _grid = 11;

  Color _lerpColor(Color a, Color b) => Color.lerp(a, b, t)!;

  static Color _withAlpha(Color c, double a) =>
      c.withValues(alpha: (c.a * a).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    final double w = width;
    final double h = height;
    final double radius = h * 0.44;
    final Rect track = Rect.fromLTWH(0, 0, w, h);
    final RRect trackRRect = RRect.fromRectAndRadius(track, Radius.circular(radius));

    // a) 内凹胶囊轨道：深炭黑 → 柔和银灰，随 t 插值。
    final Color trackStart = _lerpColor(
      const Color(0xFF06070B),
      const Color(0xFFD2DAE6),
    );
    final Color trackEnd = _lerpColor(
      const Color(0xFF10131C),
      const Color(0xFFE6EBF3),
    );
    final Paint fill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[trackStart, trackEnd],
      ).createShader(track);

    // b) 贴合轨道活动侧外缘的局部霓虹辉光弧（先画外溢柔光，再画轨道本体与亮芯，
    //    让辉光像参考图一样从轨道外边缘自然漫射出来，不把整圈涂成均匀光环）。
    _drawGlowArc(canvas, track, trackRRect, radius);

    canvas.drawRRect(trackRRect, fill);
    // 轨道外圈极细物理轮廓边线（非发光侧保持暗哑收敛）。
    canvas.drawRRect(
      trackRRect.deflate(0.4),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = _lerpColor(const Color(0x26FFFFFF), const Color(0x40FFFFFF)),
    );
    // 内凹顶缘微阴影 / 浅色态柔光。
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        track.deflate(1.6),
        Radius.circular((radius - 1.6).clamp(0, radius)),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = _lerpColor(const Color(0x14000000), const Color(0x38FFFFFF)),
    );
    // 锐利霓虹亮芯叠在轨道边缘之上，还原参考图左下/左侧那道紧贴轮廓的亮蓝白弧线。
    _drawGlowCore(canvas, track, trackRRect);

    // c) 磨砂玻璃方圆滑块（Squircle Thumb）。
    final double thumbSize = h - 6;
    final double travel = w - thumbSize - 6;
    final double left = 3 + travel * t;
    final Rect thumbRect = Rect.fromLTWH(left, 3, thumbSize, thumbSize);
    final RRect thumb = RRect.fromRectAndRadius(
      thumbRect,
      Radius.circular(thumbSize * 0.34),
    );
    // 滑块投影。
    canvas.drawRRect(
      thumb.shift(const Offset(0, 1.5)),
      Paint()
        ..color = _lerpColor(const Color(0x88000000), const Color(0x28000000))
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5),
    );
    // 磨砂玻璃主体渐变：暗色态左侧受冷蓝边缘光照亮、向右下渐暗；浅色态右侧受暖金光照亮。
    final Color thumbLightSide = _lerpColor(
      const Color(0xFF4F5D78),
      const Color(0xFFFFFFFF),
    );
    final Color thumbMid = _lerpColor(
      const Color(0xFF232938),
      const Color(0xFFFFF8EC),
    );
    final Color thumbShadowSide = _lerpColor(
      const Color(0xFF151822),
      const Color(0xFFEDE2CE),
    );
    final Alignment glowOriginAlign = Alignment.lerp(
      const Alignment(-0.95, 0.15),
      const Alignment(0.95, 0.15),
      t,
    )!;
    final Alignment oppositeAlign = Alignment.lerp(
      const Alignment(0.95, -0.25),
      const Alignment(-0.95, -0.25),
      t,
    )!;
    canvas.drawRRect(
      thumb,
      Paint()
        ..shader = LinearGradient(
          begin: glowOriginAlign,
          end: oppositeAlign,
          stops: const <double>[0.0, 0.42, 1.0],
          colors: <Color>[thumbLightSide, thumbMid, thumbShadowSide],
        ).createShader(thumbRect),
    );
    // 滑块内部靠近发光侧的柔和冷蓝/暖金透光晕（还原参考图滑块左缘被霓虹点亮的通透玻璃感）。
    canvas.save();
    canvas.clipRRect(thumb);
    final Offset innerGlowCenter = Offset(
      thumbRect.left + thumbSize * t,
      thumbRect.top + thumbSize * 0.58,
    );
    canvas.drawRect(
      thumbRect,
      Paint()
        ..shader = RadialGradient(
          center: Alignment(
            (innerGlowCenter.dx - thumbRect.center.dx) / (thumbSize * 0.5),
            (innerGlowCenter.dy - thumbRect.center.dy) / (thumbSize * 0.5),
          ),
          radius: 0.92,
          colors: <Color>[
            _lerpColor(const Color(0x78A8C9FF), const Color(0x66FFD27D)),
            _lerpColor(const Color(0x206FA8FF), const Color(0x18FF9F1C)),
            const Color(0x00000000),
          ],
          stops: const <double>[0.0, 0.45, 1.0],
        ).createShader(thumbRect),
    );
    canvas.restore();
    // 沿滑块圆角轮廓的定向高光描边（紧贴 Squircle 曲线，不再切角）。
    canvas.drawRRect(
      thumb.deflate(0.55),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..shader = LinearGradient(
          begin: glowOriginAlign,
          end: oppositeAlign,
          stops: const <double>[0.0, 0.45, 1.0],
          colors: <Color>[
            _lerpColor(const Color(0xF5F4F9FF), const Color(0xFFFFD88A)),
            _lerpColor(const Color(0x55B8D0FF), const Color(0x70FFFFFF)),
            _lerpColor(const Color(0x28FFFFFF), const Color(0x40C9B89A)),
          ],
        ).createShader(thumbRect),
    );

    // d) 11×11 像素点阵：弯月+暗格+双星 ↔ 暖金太阳，按列错峰变形。
    _drawDots(canvas, thumbRect);
  }

  /// 局部发光弧的径向渐变化着色器：圆心紧跟滑块外缘（左→右），仅照亮活动一侧弧段。
  Shader _rimGlowShader(
    Rect track, {
    required Color peak,
    required Color mid,
  }) {
    final double h = track.height;
    final double cx = track.left + h * 0.12 + (track.width - h * 0.24) * t;
    final double cy = track.top + h * 0.62;
    final double r = h * 0.78;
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

  void _drawGlowArc(Canvas canvas, Rect track, RRect trackRRect, double radius) {
    // 宽柔外溢辉光 + 中层泛光：只亮在滑块所在一侧圆角边缘，随 t 平滑平移。
    final Color outerColor = _lerpColor(
      const Color(0x885C9BFF),
      const Color(0x78FF9F1C),
    );
    final Color midColor = _lerpColor(
      const Color(0xCC9DC5FF),
      const Color(0xBBFFC966),
    );
    final Paint outerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7.5
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7.5)
      ..shader = _rimGlowShader(
        track,
        peak: outerColor,
        mid: _withAlpha(outerColor, 0.45),
      );
    canvas.drawRRect(trackRRect.inflate(1.2), outerPaint);

    final Paint midPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.4
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.8)
      ..shader = _rimGlowShader(
        track,
        peak: midColor,
        mid: _withAlpha(midColor, 0.35),
      );
    canvas.drawRRect(trackRRect.inflate(0.3), midPaint);
  }

  void _drawGlowCore(Canvas canvas, Rect track, RRect trackRRect) {
    final Color coreColor = _lerpColor(
      const Color(0xFFF6FAFF),
      const Color(0xFFFFF5DC),
    );
    final Color coreMid = _lerpColor(
      const Color(0xAA8BB8FF),
      const Color(0x99FFB84D),
    );
    final Paint corePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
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
    final double margin = size * 0.16;
    final double inner = size - margin * 2;
    final double step = inner / _grid;
    final double dotSize = step * 0.74;
    final double half = dotSize * 0.5;
    final Radius dotRadius = Radius.circular((dotSize * 0.22).clamp(0.4, 1.4));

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
        final double dimSunAlpha = sunDim ? 0.18 * localT : 0.0;
        final double dimAlpha = (dimMoonAlpha + dimSunAlpha).clamp(0.0, 1.0);

        final double cx = thumbRect.left + margin + (col + 0.5) * step;
        final double cy = thumbRect.top + margin + (row + 0.5) * step;
        final Offset center = Offset(cx, cy);

        if (dimAlpha > 0.01) {
          final Color dimColor = Color.lerp(
            const Color(0xFFFFFFFF),
            const Color(0xFFE08A00),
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
          final Color sunColor = const Color(0xFFFF8C00);
          final Color color = Color.lerp(moonColor, sunColor, localT)!;
          final double s = 0.72 + 0.28 * intensity;
          final double r = half * s;
          final RRect pixel = RRect.fromRectAndRadius(
            Rect.fromCenter(center: center, width: r * 2, height: r * 2),
            dotRadius,
          );
          if (intensity > 0.55) {
            canvas.drawRRect(
              pixel,
              Paint()
                ..color = color.withValues(alpha: 0.42 * intensity)
                ..maskFilter = MaskFilter.blur(BlurStyle.normal, dotSize * 0.75),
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
      oldDelegate.height != height;
}
