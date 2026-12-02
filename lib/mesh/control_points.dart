import 'dart:math' as math;

/// 一块流体背景的控制点参数（对齐 MeiloX 的 ControlPointConf）。
///
/// 坐标 x/y 定义在 [-1,1] 的单位方格里（0 是中心）；ur/vr 是切线角度（弧度），
/// up/vp 是切线长度倍率 —— 两者合成贝塞尔曲面的两条切向量，决定这块面
/// 往哪儿鼓、鼓多高。25 个控制点里绝大多数是 ur=vr=0、up=vp=1 的平点，
/// 只有三五个鼓包，这才是它看起来像流体而不像万花筒的原因。
class ControlPointConf {
  const ControlPointConf(
    this.cx,
    this.cy,
    this.x,
    this.y, [
    this.ur = 0,
    this.vr = 0,
    this.up = 1,
    this.vp = 1,
  ]);

  final int cx;
  final int cy;
  final double x;
  final double y;
  final double ur;
  final double vr;
  final double up;
  final double vp;
}

/// 一组完整的控制点（对齐 ControlPointPreset）。
class ControlPointPreset {
  const ControlPointPreset(this.width, this.height, this.conf);

  final int width;
  final int height;
  final List<ControlPointConf> conf;

  int get length => width * height;
}

/// 展开后的控制点：位置 + 预算好的两条切线向量。
///
/// 切线在构造时算一次就够（原来是 getter，每帧每 patch 每个轴都重算一次
/// cos/sin：4 万顶点下那点三角函数能吃掉几毫秒，而它整帧都不变）。
class ControlPoint {
  ControlPoint({
    required this.x,
    required this.y,
    double ur = 0,
    double vr = 0,
    double up = 1,
    double vp = 1,
  }) : ux = up * math.cos(ur),
       uy = up * math.sin(ur),
       vx = -vp * math.sin(vr),
       vy = vp * math.cos(vr);

  double x;
  double y;

  /// u 方向切线。
  final double ux;
  final double uy;

  /// v 方向切线。
  final double vx;
  final double vy;
}

/// 程序化生成一组控制点（对齐 ControlPointGenerator.kt）。
///
/// 与 6 组手调预设并列：预设是「设计师觉得好看的那几种」，这里生成的是
/// 「每次冷启都可能不一样的那一种」。源码里 80% 走预设、20% 走这里
/// （MeshGradientRenderer.kt:264-268），所以它算不上主角，但少了它，
/// 同一个封面在每台机器上的背景就完全一致了 —— 反而没那么活。
ControlPointPreset generateControlPoints({
  math.Random? random,
  int width = 5,
  int height = 5,
  double? variationFraction,
  double? normalOffset,
  double blendFactor = 0.8,
  int? smoothIters,
  double? smoothFactor,
  double? smoothModifier,
}) {
  final rnd = random ?? math.Random();
  final vf = variationFraction ?? _range(rnd, 0.4, 0.6);
  final offsetAmt = normalOffset ?? _range(rnd, 0.3, 0.6);
  final iters = smoothIters ?? 3 + rnd.nextInt(3); // nextInt(3,6) 即 3..5
  final sFactor = smoothFactor ?? _range(rnd, 0.2, 0.3);
  final sModifier = smoothModifier ?? _range(rnd, -0.1, -0.05);

  final w = width;
  final h = height;
  final dx = w == 1 ? 0.0 : 2.0 / (w - 1);
  final dy = h == 1 ? 0.0 : 2.0 / (h - 1);

  final conf = <ControlPointConf>[];

  for (var j = 0; j < h; j++) {
    for (var i = 0; i < w; i++) {
      final baseX = w == 1 ? 0.0 : i / (w - 1) * 2 - 1;
      final baseY = h == 1 ? 0.0 : j / (h - 1) * 2 - 1;
      final isBorder = i == 0 || i == w - 1 || j == 0 || j == h - 1;

      final pertX = isBorder ? 0.0 : _range(rnd, -vf * dx, vf * dx);
      final pertY = isBorder ? 0.0 : _range(rnd, -vf * dy, vf * dy);
      var x = baseX + pertX;
      var y = baseY + pertY;

      final ur = isBorder ? 0.0 : _range(rnd, -60, 60) * math.pi / 180;
      final vr = isBorder ? 0.0 : _range(rnd, -60, 60) * math.pi / 180;
      final up = isBorder ? 1.0 : _range(rnd, 0.8, 1.2);
      final vp = isBorder ? 1.0 : _range(rnd, 0.8, 1.2);

      if (!isBorder) {
        // 噪声梯度当法线，把点沿山脊方向推开一点；越靠边界推得越少，
        // 免得边界被拉得和邻居不一致、露出撕口。
        final u = (baseX + 1) / 2;
        final v = (baseY + 1) / 2;
        final grad = _noiseGradient(u, v);
        final offX = grad[0] * offsetAmt;
        final offY = grad[1] * offsetAmt;

        final distToBorder = math.min(math.min(u, 1 - u), math.min(v, 1 - v));
        final weight = _smoothstep(0, 1, distToBorder);

        x =
            x * (1 - blendFactor) +
            (x + offX) * blendFactor * weight +
            x * blendFactor * (1 - weight);
        y =
            y * (1 - blendFactor) +
            (y + offY) * blendFactor * weight +
            y * blendFactor * (1 - weight);
      }

      conf.add(ControlPointConf(i, j, x, y, ur, vr, up, vp));
    }
  }

  _smoothify(conf, w, h, iters, sFactor, sModifier);
  return ControlPointPreset(w, h, List<ControlPointConf>.unmodifiable(conf));
}

double _range(math.Random rnd, double min, double max) =>
    min + rnd.nextDouble() * (max - min);

double _fract(double x) => x - x.floorToDouble();

double _noise(double x, double y) =>
    _fract(math.sin(x * 12.9898 + y * 78.233) * 43758.5453);

double _smoothNoise(double x, double y) {
  final x0 = x.floorToDouble();
  final y0 = y.floorToDouble();
  final x1 = x0 + 1;
  final y1 = y0 + 1;

  final xf = x - x0;
  final yf = y - y0;

  final u = xf * xf * (3 - 2 * xf);
  final v = yf * yf * (3 - 2 * yf);

  final n00 = _noise(x0, y0);
  final n10 = _noise(x1, y0);
  final n01 = _noise(x0, y1);
  final n11 = _noise(x1, y1);

  final nx0 = n00 * (1 - u) + n10 * u;
  final nx1 = n01 * (1 - u) + n11 * u;

  return nx0 * (1 - v) + nx1 * v;
}

/// 中心差分求噪声梯度并归一化；长度为 0 时退化成单位向量。
List<double> _noiseGradient(double x, double y, [double epsilon = 0.001]) {
  final n1 = _smoothNoise(x + epsilon, y);
  final n2 = _smoothNoise(x - epsilon, y);
  final n3 = _smoothNoise(x, y + epsilon);
  final n4 = _smoothNoise(x, y - epsilon);
  final dx = (n1 - n2) / (2 * epsilon);
  final dy = (n3 - n4) / (2 * epsilon);
  final raw = math.sqrt(dx * dx + dy * dy);
  final len = raw < 0.0001 ? 1.0 : raw;
  return <double>[dx / len, dy / len];
}

double _smoothstep(double edge0, double edge1, double x) {
  final t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// 3x3 高斯核 [[1,2,1],[2,4,2],[1,2,1]]/16 反复平滑内部点，边界钉死。
void _smoothify(
  List<ControlPointConf> conf,
  int w,
  int h,
  int iterations,
  double factor,
  double factorIterationModifier,
) {
  const kernel = <List<int>>[
    <int>[1, 2, 1],
    <int>[2, 4, 2],
    <int>[1, 2, 1],
  ];

  var grid = <List<ControlPointConf>>[
    for (var j = 0; j < h; j++)
      <ControlPointConf>[for (var i = 0; i < w; i++) conf[j * w + i]],
  ];
  var f = factor;

  for (var iter = 0; iter < iterations; iter++) {
    final next = <List<ControlPointConf>>[
      for (var j = 0; j < h; j++) List<ControlPointConf>.filled(w, grid[j][0]),
    ];
    for (var j = 0; j < h; j++) {
      for (var i = 0; i < w; i++) {
        final cur = grid[j][i];
        if (i == 0 || i == w - 1 || j == 0 || j == h - 1) {
          next[j][i] = cur;
          continue;
        }
        var sumX = 0.0;
        var sumY = 0.0;
        var sumUr = 0.0;
        var sumVr = 0.0;
        var sumUp = 0.0;
        var sumVp = 0.0;
        for (var dj = -1; dj <= 1; dj++) {
          for (var di = -1; di <= 1; di++) {
            final weight = kernel[dj + 1][di + 1].toDouble();
            final nb = grid[j + dj][i + di];
            sumX += nb.x * weight;
            sumY += nb.y * weight;
            sumUr += nb.ur * weight;
            sumVr += nb.vr * weight;
            sumUp += nb.up * weight;
            sumVp += nb.vp * weight;
          }
        }
        next[j][i] = ControlPointConf(
          cur.cx,
          cur.cy,
          cur.x * (1 - f) + (sumX / 16) * f,
          cur.y * (1 - f) + (sumY / 16) * f,
          cur.ur * (1 - f) + (sumUr / 16) * f,
          cur.vr * (1 - f) + (sumVr / 16) * f,
          cur.up * (1 - f) + (sumUp / 16) * f,
          cur.vp * (1 - f) + (sumVp / 16) * f,
        );
      }
    }
    grid = next;
    // 每轮把混合权重往目标推一点；smoothModifier 可以是负数，
    // 于是后几轮反而更「保留原形」—— 源码就这么写的，照抄。
    f = (f + factorIterationModifier).clamp(0.0, 1.0);
  }

  for (var j = 0; j < h; j++) {
    for (var i = 0; i < w; i++) {
      conf[j * w + i] = grid[j][i];
    }
  }
}
