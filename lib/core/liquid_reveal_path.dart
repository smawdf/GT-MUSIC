/// Liquid Theme Reveal 几何与物理轮廓引擎（纯 Dart / `dart:ui`）。
///
/// 职责边界：
/// - 依据实际视口尺寸、触发按钮锚点位置和归一化进度 `t ∈ [0, 1]` 计算当前物理阶段
///   与精确的联合裁剪轮廓 [Path]（细长摆动液柱、分离液滴、底部飞溅、局部涟漪、持续
///   起伏并上涨覆盖全屏的波浪液面）。
/// - 动画与同步音效共用同一个 [LiquidRevealFrame] 快照，不靠固定延时堆叠模拟同步。
/// - 所有闭合子轮廓严格按屏幕坐标系顺时针（CW）绕向构造，配合默认
///   [PathFillType.nonZero] 直接形成无孔洞、零布尔求交开销的精确并集。
library;

import 'dart:math' as math;
import 'dart:ui';

/// 液体主题切换的物理阶段。
enum LiquidRevealPhase {
  /// 未开始或已空闲。
  idle,

  /// 液柱从按钮下方流出并带摆动与分离液滴向下坠落。
  pouring,

  /// 液柱触底瞬间：飞溅水冠、弹跳小液滴、局部涟漪与底部水洼扩散。
  impact,

  /// 液体在底部积聚成持续起伏的波浪液面并平稳上涨覆盖视口。
  rising,

  /// 波峰越过视口顶部并平缓收平，完成全屏覆盖。
  settling,
}

/// 切换方向：浅→深 / 深→浅（同时影响液体相位微调与同步音效明暗音色）。
enum LiquidRevealDirection {
  toDark,
  toLight,
}

/// 单帧液体物理状态快照，动画绘制与同步音效共用这一份真值。
class LiquidRevealFrame {
  const LiquidRevealFrame({
    required this.progress,
    required this.phase,
    required this.direction,
    required this.viewportSize,
    required this.origin,
    required this.impactT,
    required this.riseStartT,
    required this.settleT,
    required this.streamTipY,
    required this.meanWaveY,
    required this.waveLevel,
    required this.splashIntensity,
    required this.rimOpacity,
  });

  /// 动画归一化进度 `[0.0, 1.0]`。
  final double progress;

  /// 当前所处物理阶段。
  final LiquidRevealPhase phase;

  /// 本次切换方向。
  final LiquidRevealDirection direction;

  /// 当前视口尺寸（逻辑像素）。
  final Size viewportSize;

  /// 液体流出起点（通常为按钮底边中点，已安全夹紧在视口内）。
  final Offset origin;

  /// 液柱触底时刻（按自由落体高度 `√(h/H)` 动态计算）。
  final double impactT;

  /// 飞溅转入全宽连续波浪上涨的时刻。
  final double riseStartT;

  /// 波面越顶收平的起始时刻。
  final double settleT;

  /// 当前液柱前端 Y 坐标。
  final double streamTipY;

  /// 当前平均液面高度 Y 坐标（从 `H` 上升至 `< 0`）。
  final double meanWaveY;

  /// 归一化液面上涨高度 `[0.0, 1.0]`（0 在视口底缘，1 完全覆盖顶缘）。
  final double waveLevel;

  /// 底部飞溅强度 `[0.0, 1.0]`（触底后快速冲高再回落）。
  final double splashIntensity;

  /// 液面边缘高光描边不透明度 `[0.0, 1.0]`。
  final double rimOpacity;

  bool get isComplete => progress >= 0.999;
}

/// 液体轮廓几何计算器（无状态纯函数，每帧零布局读取）。
class LiquidRevealGeometry {
  const LiquidRevealGeometry._();

  /// 默认动画总时长。
  static const Duration defaultDuration = Duration(milliseconds: 1180);

  /// 依据视口尺寸、按钮起点与进度计算当前物理帧快照。
  static LiquidRevealFrame evaluateFrame({
    required Size viewportSize,
    required Offset origin,
    required double progress,
    required LiquidRevealDirection direction,
  }) {
    final double w = math.max(1.0, viewportSize.width);
    final double h = math.max(1.0, viewportSize.height);
    final double t = progress.clamp(0.0, 1.0);

    // 锚点夹紧在视口安全区内，避免贴边按钮让液柱落出屏幕外。
    final double edgePad = math.min(20.0, w * 0.12);
    final double ox = origin.dx.clamp(edgePad, math.max(edgePad, w - edgePad));
    final double oy = origin.dy.clamp(0.0, math.max(0.0, h - 16.0));
    final Offset safeOrigin = Offset(ox, oy);

    // 自由落体时间 t ∝ √(fallDistance / H)：顶部按钮下落略久，底部按钮更快触底。
    final double fallDistance = math.max(16.0, h - oy);
    final double fallRatio = (fallDistance / h).clamp(0.06, 1.0);
    final double impactT =
        (0.12 + 0.14 * math.sqrt(fallRatio)).clamp(0.14, 0.27);
    final double riseStartT =
        (impactT + 0.085).clamp(impactT + 0.05, 0.40);
    const double settleT = 0.92;

    final LiquidRevealPhase phase;
    if (t <= 0.0001) {
      phase = LiquidRevealPhase.idle;
    } else if (t < impactT) {
      phase = LiquidRevealPhase.pouring;
    } else if (t < riseStartT) {
      phase = LiquidRevealPhase.impact;
    } else if (t < settleT) {
      phase = LiquidRevealPhase.rising;
    } else {
      phase = LiquidRevealPhase.settling;
    }

    // 液柱前端：带轻微初速的重力加速下落。
    final double fallP = (t / impactT).clamp(0.0, 1.0);
    final double fallEase = 0.16 * fallP + 0.84 * fallP * fallP;
    final double streamTipY = oy + fallDistance * fallEase;

    // 液面上涨高度与平均 Y。
    final double maxWaveAmp = _baseWaveAmplitude(w, h);
    final double riseU =
        t <= impactT ? 0.0 : ((t - impactT) / (1.0 - impactT)).clamp(0.0, 1.0);
    // 有机 S 曲线：初段积聚略缓、中段流畅攀升、末段柔和越顶。
    final double levelCurve = _waveRiseCurve(riseU);
    final double topClearance = maxWaveAmp * 1.9 + 24.0;
    final double meanWaveY =
        (h + 10.0) - (h + 10.0 + topClearance) * levelCurve;

    // 飞溅强度包络：触底后 0.04 内冲顶，随后 0.22 内回落。
    double splashIntensity = 0.0;
    if (t >= impactT) {
      final double dt = t - impactT;
      if (dt < 0.26) {
        final double u = dt / 0.26;
        splashIntensity = math.sin(math.pow(u, 0.65) * math.pi).clamp(0.0, 1.0);
      }
    }

    // 边缘液面微光：只在液面可见期间显示，起止柔和淡入淡出。
    double rimOpacity = 0.0;
    if (t > 0.01 && t < 0.97) {
      final double fadeIn = ((t - 0.01) / 0.06).clamp(0.0, 1.0);
      final double fadeOut = ((0.97 - t) / 0.10).clamp(0.0, 1.0);
      rimOpacity = math.min(fadeIn, fadeOut);
    }

    return LiquidRevealFrame(
      progress: t,
      phase: phase,
      direction: direction,
      viewportSize: Size(w, h),
      origin: safeOrigin,
      impactT: impactT,
      riseStartT: riseStartT,
      settleT: settleT,
      streamTipY: streamTipY,
      meanWaveY: meanWaveY,
      waveLevel: levelCurve,
      splashIntensity: splashIntensity,
      rimOpacity: rimOpacity,
    );
  }

  /// 生成当前帧完整的液体联合轮廓 [Path]（液柱 + 液滴 + 飞溅 + 局部涟漪 + 波浪液面）。
  static Path buildPath(LiquidRevealFrame frame) {
    final Path path = Path()..fillType = PathFillType.nonZero;
    final double w = frame.viewportSize.width;
    final double h = frame.viewportSize.height;
    final double t = frame.progress;

    if (t <= 0.0001) return path;
    if (t >= 0.999) {
      path.addRect(Rect.fromLTWH(0, 0, w, h));
      return path;
    }

    final double phaseSign =
        frame.direction == LiquidRevealDirection.toDark ? 1.0 : -1.0;

    // 1. 底部积聚水洼 + 局部涟漪 + 持续起伏上涨的波浪液面
    if (t >= frame.impactT) {
      _addRisingWaveBasin(path, frame, phaseSign);
    }

    // 2. 触底飞溅水冠与弹跳小液滴
    if (t >= frame.impactT && t < frame.impactT + 0.30) {
      _addImpactSplash(path, frame, phaseSign);
    }

    // 3. 按钮下方流出的细长摆动液柱 + 粗细变化 + 液面接近时自然拉断收口
    _addPouringStream(path, frame, phaseSign);

    // 4. 沿液柱分离下落的自由液滴
    _addDetachedDroplets(path, frame, phaseSign);

    return path;
  }

  /// 仅描绘当前波浪液面顶缘与液柱边缘的极细高光路径（非遮罩，只作液体边界质感提示）。
  static Path buildMeniscusRimPath(LiquidRevealFrame frame) {
    final Path rim = Path();
    if (frame.rimOpacity <= 0.01 || frame.progress < frame.impactT) return rim;

    final double w = frame.viewportSize.width;
    final double h = frame.viewportSize.height;
    final double phaseSign =
        frame.direction == LiquidRevealDirection.toDark ? 1.0 : -1.0;
    final double riseU =
        ((frame.progress - frame.impactT) / (1.0 - frame.impactT))
            .clamp(0.0, 1.0);
    final List<Offset> pts = _sampleWaveCrest(frame, riseU, phaseSign, w, h);
    if (pts.length < 2) return rim;

    rim.moveTo(pts.first.dx, pts.first.dy);
    for (int i = 0; i < pts.length - 1; i++) {
      final Offset p0 = pts[i];
      final Offset p1 = pts[i + 1];
      final Offset mid = Offset((p0.dx + p1.dx) * 0.5, (p0.dy + p1.dy) * 0.5);
      rim.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }
    rim.lineTo(pts.last.dx, pts.last.dy);
    return rim;
  }

  /// 计算波浪在横坐标 `x` 处的实际液面 Y（供波浪本体、液滴吞没判断和高光共用）。
  static double waveSurfaceYAt(
    LiquidRevealFrame frame,
    double x,
    double phaseSign,
  ) {
    final double w = frame.viewportSize.width;
    final double h = frame.viewportSize.height;
    if (frame.progress < frame.impactT) return h + 24.0;
    final double riseU =
        ((frame.progress - frame.impactT) / (1.0 - frame.impactT))
            .clamp(0.0, 1.0);
    return _waveYAt(frame, riseU, x, phaseSign, w, h);
  }

  // ── 内部几何构造 ──────────────────────────────────────────────────────────

  static double _baseWaveAmplitude(double w, double h) =>
      (math.min(w, h) * 0.044).clamp(13.0, 26.0);

  /// 有机上升曲线：触底后先柔和积聚，再饱满上涌，末段平稳越顶。
  static double _waveRiseCurve(double u) {
    final double x = u.clamp(0.0, 1.0);
    // 组合 easeInOutCubic 与略提前的流畅推进，让中段视觉最饱满。
    final double smooth = x * x * (3.0 - 2.0 * x);
    final double power = math.pow(x, 1.18).toDouble();
    return (0.58 * smooth + 0.42 * power).clamp(0.0, 1.0);
  }

  /// 液柱中心线在比例 `s ∈ [0, 1]` 处的水平摆动坐标。
  static double _streamCenterX(
    LiquidRevealFrame frame,
    double s,
    double phaseSign,
  ) {
    final double w = frame.viewportSize.width;
    final double t = frame.progress;
    final double swayAmp = math.min(w * 0.026, 11.5);
    final double env = math.sin(s * math.pi);
    final double primary =
        math.sin(s * 5.2 - t * 18.5 + phaseSign * 0.6) * swayAmp * env;
    final double secondary =
        math.sin(s * 9.4 - t * 27.5 - phaseSign * 1.1) *
        (swayAmp * 0.36) *
        s *
        (1.0 - 0.35 * s);
    return frame.origin.dx + (primary + secondary) * phaseSign;
  }

  /// 构造顺时针（CW）液柱与按钮下方弯月面颈部。
  static void _addPouringStream(
    Path path,
    LiquidRevealFrame frame,
    double phaseSign,
  ) {
    final double w = frame.viewportSize.width;
    final double h = frame.viewportSize.height;
    final double t = frame.progress;
    final double ox = frame.origin.dx;
    final double oy = frame.origin.dy;

    // 当上升液面接近起点上方 18dp 时，液柱自然变细并断开，避免在液面之上留悬柱。
    final double waveAtOrigin = waveSurfaceYAt(frame, ox, phaseSign);
    final double pinchProximity =
        ((waveAtOrigin - oy) / math.max(56.0, h * 0.16)).clamp(0.0, 1.0);
    final double lateFade =
        t < 0.56 ? 1.0 : ((0.80 - t) / 0.24).clamp(0.0, 1.0);
    final double streamStrength = math.min(pinchProximity, lateFade);
    if (streamStrength <= 0.015) return;

    // 底部落点：触底前到 streamTipY，触底后无缝插入当前波面下方 16dp（nonZero 自动融合）。
    final double bottomY = t < frame.impactT
        ? frame.streamTipY
        : math.min(h + 8.0, waveAtOrigin + 18.0);
    if (bottomY <= oy + 2.0) return;

    final double baseHalfW =
        (w * 0.0185).clamp(5.2, 11.5) * (0.25 + 0.75 * streamStrength);
    final double openRamp = (t / 0.05).clamp(0.0, 1.0);
    final double nozzleHalfW =
        baseHalfW * (1.55 + 0.25 * math.sin(t * 22.0)) * openRamp;

    // 按钮底部的弯月面悬滴（CW 椭圆帽，下缘切齐按钮底边，不向上侵蚀按钮本体）。
    if (nozzleHalfW > 1.2) {
      final double bulbRx = nozzleHalfW * 1.12;
      final double bulbRy = math.max(3.2, baseHalfW * 0.72) * openRamp;
      path.addOval(
        Rect.fromCenter(
          center: Offset(ox, oy + bulbRy * 0.95),
          width: bulbRx * 2.0,
          height: bulbRy * 2.0,
        ),
      );
    }

    const int segments = 22;
    final List<Offset> leftPts = <Offset>[];
    final List<Offset> rightPts = <Offset>[];
    final double length = bottomY - oy;
    final bool fallingHead = t < frame.impactT;

    for (int i = 0; i <= segments; i++) {
      final double s = i / segments;
      final double y = oy + length * s;
      final double cx = _streamCenterX(frame, s, phaseSign);

      // 粗细变化：顶部弯月颈部较宽 -> 中段毛细收缩 + 行波粗细脉动 -> 下落液头微鼓。
      final double neckFlare = 1.0 + 0.72 * math.exp(-s * 11.0);
      final double waistSlim = 0.56 + 0.44 * (1.0 - math.sin(s * math.pi) * 0.65);
      final double capillaryPulse =
          1.0 +
          0.26 * math.sin(s * 10.5 - t * 25.0 + phaseSign) +
          0.13 * math.cos(s * 17.0 - t * 34.0);
      double tipBulge = 1.0;
      if (fallingHead) {
        // 下落时最末端形成饱满的重力水滴头，触底瞬间自然融入水洼。
        if (s > 0.82) {
          final double u = (s - 0.82) / 0.18;
          tipBulge = 1.0 + 0.78 * math.sin(u * math.pi * 0.85);
        }
      } else {
        // 触底后在入水处轻微张开成漏斗过渡，让液柱和液面柔和衔接。
        if (s > 0.76) {
          final double u = (s - 0.76) / 0.24;
          tipBulge = 1.0 + 0.85 * u * u;
        }
      }

      final double hw =
          math.max(1.8, baseHalfW * neckFlare * waistSlim * capillaryPulse * tipBulge);
      leftPts.add(Offset(cx - hw, y));
      rightPts.add(Offset(cx + hw, y));
    }

    // 严格按顺时针（顶左 -> 顶右 -> 右沿向下 -> 圆弧液头 -> 左沿向上 -> 闭合）描边。
    path.moveTo(leftPts.first.dx, leftPts.first.dy);
    path.lineTo(rightPts.first.dx, rightPts.first.dy);
    for (int i = 1; i < rightPts.length; i++) {
      final Offset prev = rightPts[i - 1];
      final Offset curr = rightPts[i];
      final Offset mid =
          Offset((prev.dx + curr.dx) * 0.5, (prev.dy + curr.dy) * 0.5);
      path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
    }
    path.lineTo(rightPts.last.dx, rightPts.last.dy);

    // 底部圆润液头（右 -> 底 -> 左，CW 弧）。
    final double tipCx = (leftPts.last.dx + rightPts.last.dx) * 0.5;
    final double tipHalfW = (rightPts.last.dx - leftPts.last.dx) * 0.5;
    final double tipDepth = fallingHead ? tipHalfW * 1.32 : tipHalfW * 0.5;
    path.cubicTo(
      rightPts.last.dx,
      bottomY + tipDepth * 0.85,
      tipCx + tipHalfW * 0.48,
      bottomY + tipDepth,
      tipCx,
      bottomY + tipDepth,
    );
    path.cubicTo(
      tipCx - tipHalfW * 0.48,
      bottomY + tipDepth,
      leftPts.last.dx,
      bottomY + tipDepth * 0.85,
      leftPts.last.dx,
      bottomY,
    );

    for (int i = leftPts.length - 2; i >= 0; i--) {
      final Offset prev = leftPts[i + 1];
      final Offset curr = leftPts[i];
      final Offset mid =
          Offset((prev.dx + curr.dx) * 0.5, (prev.dy + curr.dy) * 0.5);
      path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
    }
    path.lineTo(leftPts.first.dx, leftPts.first.dy);
    path.close();
  }

  /// 沿液柱分离下落的 5 颗独立液滴（带速度拉伸水滴形，入水自动融合）。
  static void _addDetachedDroplets(
    Path path,
    LiquidRevealFrame frame,
    double phaseSign,
  ) {
    final double w = frame.viewportSize.width;
    final double h = frame.viewportSize.height;
    final double t = frame.progress;
    final double oy = frame.origin.dy;
    final double fallDist = math.max(24.0, h - oy);
    final double scale = (w / 390.0).clamp(0.85, 1.45);

    // 5 组确定性液滴参数：(释放时刻, 相对偏移比例, 横向漂移, 半径, 下落倍率)
    const List<(double, double, double, double, double)> specs =
        <(double, double, double, double, double)>[
      (0.055, 0.22, -16.0, 4.4, 1.05),
      (0.105, 0.40, 19.0, 3.6, 1.18),
      (0.165, 0.30, -23.0, 3.3, 0.96),
      (0.245, 0.18, 14.0, 4.0, 1.10),
      (0.460, 0.12, -11.0, 4.8, 1.22),
    ];

    for (int i = 0; i < specs.length; i++) {
      final (double t0, double s0, double driftX, double r0, double speedMult) =
          specs[i];
      if (t <= t0) continue;
      final double dt = t - t0;
      final double duration = (frame.impactT * 1.15) / speedMult;
      final double u = dt / math.max(0.10, duration);
      if (u > 1.35) continue;

      final double startY = oy + fallDist * s0 * 0.45;
      final double startX = _streamCenterX(frame, s0, phaseSign);
      final double x = startX + driftX * phaseSign * scale * (1.0 - math.exp(-u * 2.2));
      final double y = startY + (h - startY + 12.0) * (0.20 * u + 0.80 * u * u);

      // 一旦落入上涨液面以下 4dp 即被吸收。
      final double surfaceY = waveSurfaceYAt(frame, x, phaseSign);
      if (y - r0 * scale > surfaceY + 4.0) continue;

      final double fade = u < 0.12 ? (u / 0.12) : 1.0;
      final double rx = r0 * scale * (0.78 + 0.22 * fade);
      final double ry = rx * (1.28 + 0.55 * u.clamp(0.0, 1.0));
      _addTeardropCW(path, Offset(x, y), rx, ry);
    }
  }

  /// 触底飞溅水冠与 9 颗抛物线弹跳小液滴。
  static void _addImpactSplash(
    Path path,
    LiquidRevealFrame frame,
    double phaseSign,
  ) {
    final double w = frame.viewportSize.width;
    final double h = frame.viewportSize.height;
    final double dt = frame.progress - frame.impactT;
    if (dt < 0.0) return;

    final double impactX = _streamCenterX(frame, 1.0, phaseSign);
    final double splashScale = (math.min(w, h) / 420.0).clamp(0.85, 1.55);

    // A. 左右两翼弧形飞溅水冠（触底后 0.24 内冲起并柔化回落，末端配圆润液珠）
    final double crownU = (dt / 0.24).clamp(0.0, 1.0);
    if (crownU > 0.0 && crownU < 1.0) {
      final double rise = math.sin(math.pow(crownU, 0.52) * math.pi);
      final double spreadBase = (26.0 + 96.0 * crownU) * splashScale;
      final double crownH =
          math.min(h * 0.13, 88.0 * splashScale) * rise;

      for (final double side in const <double>[-1.0, 1.0]) {
        final double asym = (side * phaseSign > 0) ? 1.08 : 0.90;
        final double tipX = impactX + side * spreadBase * asym;
        final double tipY = h - crownH * asym;
        final double innerBaseX =
            impactX + side * (6.0 + 18.0 * crownU) * splashScale;
        final double outerBaseX =
            impactX + side * (24.0 + 78.0 * crownU) * splashScale;
        final double baseY = h + 6.0;
        final double ctrlInnerX = impactX + side * (spreadBase * 0.42 * asym);
        final double ctrlOuterX = impactX + side * (spreadBase * 0.94 * asym);
        final double ctrlY = h - crownH * 0.72 * asym;

        // 严格保证左右两翼都按顺时针（CW）绕向，并在尖端叠加小液珠让水冠圆润自然。
        if (side > 0) {
          path.moveTo(innerBaseX, baseY);
          path.quadraticBezierTo(ctrlInnerX, ctrlY, tipX, tipY);
          path.quadraticBezierTo(
            ctrlOuterX,
            ctrlY + 10.0 * splashScale,
            outerBaseX,
            baseY,
          );
          path.close();
        } else {
          path.moveTo(outerBaseX, baseY);
          path.quadraticBezierTo(
            ctrlOuterX,
            ctrlY + 10.0 * splashScale,
            tipX,
            tipY,
          );
          path.quadraticBezierTo(ctrlInnerX, ctrlY, innerBaseX, baseY);
          path.close();
        }

        final double beadR = (3.8 * splashScale * rise).clamp(1.2, 6.0);
        path.addOval(
          Rect.fromCircle(center: Offset(tipX, tipY), radius: beadR),
        );
      }
    }

    // B. 10 颗抛物线弹跳水珠（左右非对称分布，初速度干脆，随重力回落入波面）
    const List<(double, double, double, double)> droplets =
        <(double, double, double, double)>[
      (-0.96, 1.12, 5.4, 0.000),
      (-0.66, 1.35, 4.4, 0.004),
      (-0.36, 1.05, 3.8, 0.010),
      (-1.24, 0.88, 3.9, 0.006),
      (-1.48, 0.68, 3.2, 0.012),
      (0.30, 1.18, 4.2, 0.004),
      (0.62, 1.38, 4.9, 0.000),
      (0.94, 1.06, 4.5, 0.008),
      (1.24, 0.84, 3.7, 0.012),
      (-0.14, 1.42, 3.5, 0.014),
    ];

    for (final (double vxFactor, double vyFactor, double rad, double delay)
        in droplets) {
      final double localDt = dt - delay;
      if (localDt <= 0.0) continue;
      final double u = localDt / 0.26;
      if (u >= 1.15) continue;

      final double vx = vxFactor * phaseSign * 124.0 * splashScale;
      final double peakH =
          math.min(h * 0.185, 134.0 * splashScale) * vyFactor;
      final double x = impactX + vx * math.pow(u, 0.82);
      final double y = h - 4.0 * peakH * math.pow(u, 0.78) * (1.0 - 0.85 * u);
      final double surfaceY = waveSurfaceYAt(frame, x, phaseSign);
      if (y - rad * splashScale > surfaceY + 4.0) continue;

      final double r = rad * splashScale * (1.0 - 0.22 * u).clamp(0.45, 1.0);
      final double vySlope = (1.0 - 1.70 * u).abs();
      _addTeardropCW(
        path,
        Offset(x, y),
        r * (0.85 + 0.15 * (1.0 - vySlope.clamp(0.0, 1.0))),
        r * (1.0 + 0.35 * vySlope.clamp(0.0, 1.0)),
      );
    }
  }

  /// 底部积聚水洼 + 局部涟漪 + 全宽持续起伏上涨的波浪液面（严格 CW）。
  static void _addRisingWaveBasin(
    Path path,
    LiquidRevealFrame frame,
    double phaseSign,
  ) {
    final double w = frame.viewportSize.width;
    final double h = frame.viewportSize.height;
    final double riseU =
        ((frame.progress - frame.impactT) / (1.0 - frame.impactT))
            .clamp(0.0, 1.0);
    if (riseU <= 0.0) return;

    final List<Offset> crest = _sampleWaveCrest(frame, riseU, phaseSign, w, h);
    if (crest.length < 2) return;

    // 顺时针闭合：左端 -> 沿波峰向右平滑样条 -> 右底 -> 左底 -> 闭合。
    path.moveTo(crest.first.dx, crest.first.dy);
    for (int i = 0; i < crest.length - 1; i++) {
      final Offset p0 = crest[i];
      final Offset p1 = crest[i + 1];
      final Offset mid = Offset((p0.dx + p1.dx) * 0.5, (p0.dy + p1.dy) * 0.5);
      path.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }
    path.lineTo(crest.last.dx, crest.last.dy);
    path.lineTo(crest.last.dx, h + 16.0);
    path.lineTo(crest.first.dx, h + 16.0);
    path.close();
  }

  static List<Offset> _sampleWaveCrest(
    LiquidRevealFrame frame,
    double riseU,
    double phaseSign,
    double w,
    double h,
  ) {
    const int steps = 38;
    const double padX = 6.0;
    final List<Offset> pts = <Offset>[];
    for (int i = 0; i <= steps; i++) {
      final double nx = i / steps;
      final double x = -padX + (w + padX * 2.0) * nx;
      final double y = _waveYAt(frame, riseU, x, phaseSign, w, h);
      pts.add(Offset(x, y));
    }
    return pts;
  }

  /// 计算波浪液面在 `(x, riseU)` 处的 Y 坐标：
  /// 包含：初期从落点向两侧铺开的水洼、局部辐射涟漪、三谐波连续起伏浪面和末段平缓收平。
  static double _waveYAt(
    LiquidRevealFrame frame,
    double riseU,
    double x,
    double phaseSign,
    double w,
    double h,
  ) {
    final double nx = (x / math.max(1.0, w)).clamp(-0.05, 1.05);
    final double impactX = _streamCenterX(frame, 1.0, phaseSign);
    final double distFromImpact = (x - impactX).abs();

    // 1. 初期水洼铺展：riseU ∈ [0, 0.16] 时液面先在落点拱起并迅速向左右边界铺开。
    final double spreadU = (riseU / 0.16).clamp(0.0, 1.0);
    final double maxRadius = math.max(impactX, w - impactX) + 48.0;
    final double puddleRadius = 24.0 + maxRadius * (1.0 - math.pow(1.0 - spreadU, 2.2));
    double puddleDip = 0.0;
    if (spreadU < 1.0 && distFromImpact > puddleRadius * 0.55) {
      final double outside =
          ((distFromImpact - puddleRadius * 0.55) /
                  math.max(24.0, puddleRadius * 0.65))
              .clamp(0.0, 1.0);
      puddleDip = (h * 0.09 + 24.0) * outside * outside * (1.0 - spreadU);
    }

    // 2. 持续起伏的三谐波行进波（在上涨期最活跃，越过顶缘时自然归平）。
    final double baseAmp = _baseWaveAmplitude(w, h);
    final double ampRampIn = (riseU / 0.10).clamp(0.0, 1.0);
    final double ampSettleOut =
        riseU < 0.84 ? 1.0 : ((1.0 - riseU) / 0.16).clamp(0.0, 1.0);
    final double amp = baseAmp * ampRampIn * ampSettleOut;

    final double t = frame.progress;
    final double w1 = math.sin(nx * math.pi * 2.55 + t * 11.5 * phaseSign);
    final double w2 =
        0.52 * math.sin(nx * math.pi * 5.20 - t * 16.5 * phaseSign + 0.85);
    final double w3 =
        0.24 * math.sin(nx * math.pi * 9.40 + t * 23.0 * phaseSign + 2.10);
    final double travelingWave = amp * (w1 + w2 + w3) * 0.62;

    // 3. 落点辐射出的局部高频涟漪（在触底后 0.45 内明显可见，随后自然阻尼衰减）。
    final double dtImpact = math.max(0.0, t - frame.impactT);
    final double rippleDecayT = math.exp(-dtImpact * 5.6);
    final double rippleDecayX =
        math.exp(-distFromImpact / math.max(68.0, w * 0.24));
    final double rippleAmp = baseAmp * 0.78 * rippleDecayT * rippleDecayX;
    final double rippleWave =
        rippleAmp *
        math.cos(distFromImpact * 0.078 - dtImpact * 34.0);

    // 4. 落点正下方轻微冲击凹/涌，增加流体动能感。
    final double impactMound =
        -baseAmp *
        0.55 *
        math.exp(-dtImpact * 7.0) *
        math.exp(-(distFromImpact * distFromImpact) / math.max(900.0, w * w * 0.015));

    return frame.meanWaveY + puddleDip + travelingWave + rippleWave + impactMound;
  }

  /// 顺时针（CW）闭合水滴轮廓（上尖略收、下腹圆润）。
  static void _addTeardropCW(Path path, Offset center, double rx, double ry) {
    if (rx <= 0.3 || ry <= 0.3) return;
    final double cx = center.dx;
    final double cy = center.dy;
    final double topY = cy - ry * 1.15;
    final double botY = cy + ry * 0.92;
    path.moveTo(cx, topY);
    path.cubicTo(
      cx + rx * 0.62,
      cy - ry * 0.45,
      cx + rx * 1.05,
      cy + ry * 0.22,
      cx + rx * 0.86,
      cy + ry * 0.62,
    );
    path.cubicTo(
      cx + rx * 0.65,
      botY,
      cx + rx * 0.28,
      botY,
      cx,
      botY,
    );
    path.cubicTo(
      cx - rx * 0.28,
      botY,
      cx - rx * 0.65,
      botY,
      cx - rx * 0.86,
      cy + ry * 0.62,
    );
    path.cubicTo(
      cx - rx * 1.05,
      cy + ry * 0.22,
      cx - rx * 0.62,
      cy - ry * 0.45,
      cx,
      topY,
    );
    path.close();
  }
}
