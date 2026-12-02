import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../music_quality.dart';

/// Apple Lossless 徽标只认「逐样本无损」这几档。
///
/// 全景声虽然底层也是 FLAC，但它当前是 6ch/16bit 下混后的空间音轨，
/// 不挂这条双波形；有损档位更不会挂。
bool isLosslessQuality(MusicQuality? q) => switch (q) {
  MusicQuality.flac ||
  MusicQuality.flac24bit ||
  MusicQuality.hires ||
  MusicQuality.master => true,
  _ => false,
};

/// 全景声 / 空间音频档位。上游枚举里就叫 `atmos`，这里留一个语义入口，
/// 将来若加 `dolby`/`spatial` 同义档只改这一处。
bool isDolbyAtmosQuality(MusicQuality? q) => switch (q) {
  MusicQuality.atmos => true,
  _ => false,
};

/// 标题里是否带显式内容标记（`(Explicit)` / `[Explicit]`，大小写不敏感）。
///
/// Apple Music 在歌名右侧摆一枚小小的 E 方块，不把括号文案塞进标题里 ——
/// 判据只认这两种写法，普通歌词里的 "explicit" 单词不算。
bool isExplicitTitle(String title) =>
    RegExp(r'\((explicit)\)|\[(explicit)\]', caseSensitive: false).hasMatch(title);

/// 进度条按下时时间戳的绘制期放大系数。
///
/// 系统开启「减少动态效果」时恒为 1；否则在 0..1 的按压进度上做
/// 1.0 → 1.06 的线性缩放（不做弹簧过冲，避免时间戳读起来抖）。
double scrubberTimeScale(double press, {bool reduced = false}) {
  if (reduced) return 1.0;
  return 1.0 + 0.06 * press.clamp(0.0, 1.0);
}

/// Apple Music 无损徽标：两条首尾收束、互相错相的平滑声波。
///
/// 纯 CustomPaint 矢量绘制，不经过 Icon/AppIcons 字形表 —— 这是品牌形状，
/// 不是语义图标。14×10 的默认盒与 11sp 胶囊文字同高。
class AmLosslessIcon extends StatelessWidget {
  const AmLosslessIcon({
    super.key,
    required this.color,
    this.width = 14.0,
    this.height = 10.0,
  });

  final Color color;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: CustomPaint(painter: _AppleLosslessWavePainter(color)),
  );
}

class _AppleLosslessWavePainter extends CustomPainter {
  const _AppleLosslessWavePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final mid = h / 2;

    // 两端留 1dp 收束区，避免笔画顶到盒边被裁掉。
    final x0 = 1.0;
    final x1 = w - 1.0;
    final span = x1 - x0;
    if (span <= 0) return;

    // 主波从下往上穿过中线，次波相位差半周（从上往下），幅度略小。
    double mainY(double t) => mid - 0.30 * h * math.sin(2 * math.pi * t);
    double secondaryY(double t) => mid + 0.26 * h * math.sin(2 * math.pi * t);

    // 端点向垂直中线收束：开口幅度 = 0，中段保持满幅。
    double taper(double t) {
      final edge = (t / 0.18).clamp(0.0, 1.0);
      final other = ((1 - t) / 0.18).clamp(0.0, 1.0);
      final s = edge * edge * (3 - 2 * edge);
      final e = other * other * (3 - 2 * other);
      return s * e;
    }

    Path wave(double Function(double) yAt) {
      final path = Path();
      const steps = 48;
      for (var i = 0; i <= steps; i++) {
        final u = i / steps;
        final t = span * u;
        final point = Offset(x0 + t, mid + (yAt(u) - mid) * taper(u));
        if (i == 0) {
          path.moveTo(point.dx, point.dy);
        } else {
          path.lineTo(point.dx, point.dy);
        }
      }
      return path;
    }

    final main = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..color = color
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final secondary = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..color = color.withValues(alpha: color.a * 0.62)
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(wave(secondaryY), secondary);
    canvas.drawPath(wave(mainY), main);
  }

  @override
  bool shouldRepaint(covariant _AppleLosslessWavePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Apple Music 空间音频徽标：一枚极简的双 D 标记（两条同心弧 + 竖笔）。
///
/// 与无损双波形同一套画法（纯 CustomPaint，不走字形表），14×10 默认盒，
/// 与 11sp 胶囊文字同高。
class AmAtmosIcon extends StatelessWidget {
  const AmAtmosIcon({
    super.key,
    required this.color,
    this.width = 14.0,
    this.height = 10.0,
  });

  final Color color;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: CustomPaint(painter: _AppleAtmosPainter(color)),
  );
}

class _AppleAtmosPainter extends CustomPainter {
  const _AppleAtmosPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cy = h / 2;
    final stroke = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..color = color
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;

    // 外侧 D：一条竖笔 + 半圆回到起笔（左半边开口）。
    final outer = Path()
      ..moveTo(2.5, h - 1)
      ..lineTo(2.5, 1)
      ..lineTo(w * 0.42, 1)
      ..arcTo(Rect.fromLTWH(2.5, 1, w * 0.42 * 2, h - 2), -math.pi / 2, math.pi, false);
    canvas.drawPath(outer, stroke);

    // 内侧小 D：比外侧收一点，两枚 D 并置正是 Dolby 的招牌轮廓。
    final inner = Path()
      ..moveTo(w * 0.62, h - 1)
      ..lineTo(w * 0.62, 1)
      ..lineTo(w * 0.78, 1)
      ..arcTo(
        Rect.fromLTWH(w * 0.62, 1, w * 0.32, h - 2),
        -math.pi / 2,
        math.pi,
        false,
      );
    canvas.drawPath(inner, stroke);
    // 中线那一笔：让双 D 在 10dp 高度里读得出「空间」而不是两个圈。
    canvas.drawLine(Offset(w * 0.5, cy), Offset(w * 0.56, cy), stroke);
  }

  @override
  bool shouldRepaint(covariant _AppleAtmosPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Apple Music 的 Explicit 小牌：11×11 的圆角方块里一枚 E。
///
/// 纯绘制而非字形：字形表在这一档没有专属符号，而 E 方块是 Apple 的内容
/// 分级标记（不是语义图标），画出来才能保证各平台尺寸一致。
class AmExplicitBadge extends StatelessWidget {
  const AmExplicitBadge({super.key, required this.color, this.size = 11.0});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _AmExplicitPainter(color)),
    );
  }
}

class _AmExplicitPainter extends CustomPainter {
  const _AmExplicitPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final edge = size.width;
    final r = BorderRadius.circular(2).toRRect(Offset.zero & size);
    canvas.drawRRect(
      r,
      Paint()
        ..isAntiAlias = true
        ..color = color.withValues(alpha: color.a * 0.22),
    );
    final tp = TextPainter(
      text: TextSpan(
        text: 'E',
        style: TextStyle(
          color: color,
          fontSize: edge * 0.78,
          height: 1,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: edge);
    tp.paint(canvas, Offset((edge - tp.width) / 2, (size.height - tp.height) / 2));
  }

  @override
  bool shouldRepaint(covariant _AmExplicitPainter oldDelegate) =>
      oldDelegate.color != color;
}
