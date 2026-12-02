import 'dart:math' as math;
import 'dart:typed_data';

import 'control_point_presets.dart';
import 'control_points.dart';

/// 一块 BHP（Bicubic Hermite Patch）网格：流体背景的骨架。
///
/// 逐行转写 MeiloX 的 BHPMesh.kt（315 行），只去掉两处：
///   1. Kotlin 把 x/y/r/g/b/u/v 七个 float 塞进同一个 FloatBuffer，这里拆成
///      positions 与 textureCoords 两个数组 —— 顶点色在源码里恒为白色，
///      颜色是 AGSL 片元着色器现采样出来的，Dart 侧改用 ImageShader 做同一件
///      事（见 lib/ui/mesh_backdrop.dart），于是 r/g/b 三个通道的贝塞尔求解
///      整段是死代码，不搬。
///   2. Buffer 换成本质类型数组：Kotlin 的 allocateDirect 是给 GL 用的，
///      Dart 的 drawVertices 直接吃 Float32List。
///
/// 为什么值得一比一复刻：这张网格决定背景里那些「鼓包」的位置和方向。
/// 6 组预设的切线角度是设计师手调的，换一套公式（哪怕只是把 Hermite 换成
/// 普通双三次）鼓包的形状就全变了 —— 所以 H 矩阵、列主序索引、u/v 与行列的
/// 交叉映射全部照抄，连 clamp 都保留。
class BhpMesh {
  BhpMesh._(
    this.gridW,
    this.gridH,
    this.positions,
    this.textureCoords,
    this.indices,
  );

  /// 顶点网格宽高（= (控制点数 - 1) x 细分档位）。
  final int gridW;
  final int gridH;

  /// 2 个 float / 顶点，定义在 [-1,1] 的裁剪空间里。
  final Float32List positions;

  /// 2 个 float / 顶点，0..1 的纹理坐标（v 已按源码翻转）。
  final Float32List textureCoords;

  final Uint16List indices;

  int get vertexCount => gridW * gridH;

  int get triangleCount => indices.length ~/ 3;

  /// 由一组控制点生成网格。[subdivision] 是每个 patch 的细分段数，
  /// 源码默认 50（5x5 控制点 → 200x200 = 4 万顶点）；这里默认 32。
  factory BhpMesh.build(ControlPointPreset preset, {int subdivision = 32}) {
    final n = subdivision.clamp(4, 50);
    final cpW = preset.width;
    final cpH = preset.height;
    if (cpW < 2 || cpH < 2) {
      throw ArgumentError('控制点至少 2x2，收到 $cpW x $cpH');
    }

    final gridW = (cpW - 1) * n;
    final gridH = (cpH - 1) * n;

    // 切线长度按网格密度归一（configureFromPreset 的 uPower/vPower）：
    // 不这么除，控制点一密鼓包就会跟着变尖。
    final uPower = 2 / (cpW - 1);
    final vPower = 2 / (cpH - 1);
    final cp = List<ControlPoint>.generate(cpW * cpH, (i) {
      final c = preset.conf[i];
      return ControlPoint(
        x: c.x,
        y: c.y,
        ur: c.ur,
        vr: c.vr,
        up: uPower * c.up,
        vp: vPower * c.vp,
      );
    });
    ControlPoint at(int x, int y) => cp[y * cpW + x];

    final positions = Float32List(gridW * gridH * 2);
    final uvs = Float32List(gridW * gridH * 2);

    final subDivM1 = n - 1 < 1 ? 1 : n - 1;
    final invTH = 1 / (subDivM1 * (cpW - 1));
    final invTW = 1 / (subDivM1 * (cpH - 1));

    final accX = Float64List(16);
    final accY = Float64List(16);

    for (var patchY = 0; patchY < cpH - 1; patchY++) {
      for (var patchX = 0; patchX < cpW - 1; patchX++) {
        final p00 = at(patchX, patchY);
        final p10 = at(patchX + 1, patchY);
        final p01 = at(patchX, patchY + 1);
        final p11 = at(patchX + 1, patchY + 1);

        _precompute(_coefficients(p00, p01, p10, p11, 0), accX);
        _precompute(_coefficients(p00, p01, p10, p11, 1), accY);

        final ax0 = accX[0], ax1 = accX[1], ax2 = accX[2], ax3 = accX[3];
        final ax4 = accX[4], ax5 = accX[5], ax6 = accX[6], ax7 = accX[7];
        final ax8 = accX[8], ax9 = accX[9], ax10 = accX[10], ax11 = accX[11];
        final ax12 = accX[12], ax13 = accX[13], ax14 = accX[14], ax15 = accX[15];

        final ay0 = accY[0], ay1 = accY[1], ay2 = accY[2], ay3 = accY[3];
        final ay4 = accY[4], ay5 = accY[5], ay6 = accY[6], ay7 = accY[7];
        final ay8 = accY[8], ay9 = accY[9], ay10 = accY[10], ay11 = accY[11];
        final ay12 = accY[12], ay13 = accY[13], ay14 = accY[14], ay15 = accY[15];

        final sX = patchX / (cpW - 1);
        final sY = patchY / (cpH - 1);

        for (var u = 0; u < n; u++) {
          final uNorm = n > 1 ? u / subDivM1 : 0.0;
          final u2 = uNorm * uNorm;
          final u3 = u2 * uNorm;

          final ux0 = u3 * ax0 + u2 * ax4 + uNorm * ax8 + ax12;
          final ux1 = u3 * ax1 + u2 * ax5 + uNorm * ax9 + ax13;
          final ux2 = u3 * ax2 + u2 * ax6 + uNorm * ax10 + ax14;
          final ux3 = u3 * ax3 + u2 * ax7 + uNorm * ax11 + ax15;

          final uy0 = u3 * ay0 + u2 * ay4 + uNorm * ay8 + ay12;
          final uy1 = u3 * ay1 + u2 * ay5 + uNorm * ay9 + ay13;
          final uy2 = u3 * ay2 + u2 * ay6 + uNorm * ay10 + ay14;
          final uy3 = u3 * ay3 + u2 * ay7 + uNorm * ay11 + ay15;

          final uvV = (1 - sY - u * invTW).clamp(0.0, 1.0);
          final rowBase = (patchY * n + u) * gridW + patchX * n;

          for (var v = 0; v < n; v++) {
            final vNorm = n > 1 ? v / subDivM1 : 0.0;
            final v2 = vNorm * vNorm;
            final v3 = v2 * vNorm;

            final px = v3 * ux0 + v2 * ux1 + vNorm * ux2 + ux3;
            final py = v3 * uy0 + v2 * uy1 + vNorm * uy2 + uy3;

            // uvU 跟着列走、uvV 跟着行并且取反 —— 行列与 u/v 是交叉映射的，
            // 抄错一处整张图就上下或左右翻面。
            final uvU = (sX + v * invTH).clamp(0.0, 1.0);

            final idx = (rowBase + v) * 2;
            positions[idx] = px;
            positions[idx + 1] = py;
            uvs[idx] = uvU;
            uvs[idx + 1] = uvV;
          }
        }
      }
    }

    final numIndices = (gridW - 1) * (gridH - 1) * 6;
    final indices = Uint16List(numIndices);
    var ii = 0;
    for (var j = 0; j < gridH - 1; j++) {
      for (var i = 0; i < gridW - 1; i++) {
        final tl = j * gridW + i;
        final tr = tl + 1;
        final bl = (j + 1) * gridW + i;
        final br = bl + 1;
        indices[ii++] = tl;
        indices[ii++] = tr;
        indices[ii++] = bl;
        indices[ii++] = tr;
        indices[ii++] = br;
        indices[ii++] = bl;
      }
    }

    return BhpMesh._(gridW, gridH, positions, uvs, indices);
  }

  /// 80% 取手调预设、20% 程序化生成（MeshGradientRenderer.kt:264-268）。
  ///
  /// 这个比例不是随手写的：预设是设计师验证过「不会难看」的六种，程序化的
  /// 那两成是留给运气 —— 全部用预设会显得每张封面都长一个样，全部程序化则
  /// 会时不时冒出一块让人眉头一皱的畸形鼓包。
  static ControlPointPreset pickPreset(math.Random random) {
    if (kControlPointPresets.isEmpty || random.nextDouble() >= 0.8) {
      return generateControlPoints(random: random);
    }
    return kControlPointPresets[random.nextInt(kControlPointPresets.length)];
  }

  /// 按 (seed, subdivision) 缓存构造好的网格，避免每次展开播放页都在主线程
  /// 重算 4 万个顶点（6 槽 LRU，内存极小且命中后 0ms 返回）。
  static final Map<int, BhpMesh> _cache = <int, BhpMesh>{};
  static const int _maxCacheEntries = 6;

  static BhpMesh? cachedForSeed(int seed, {int subdivision = 32}) {
    final key = Object.hash(seed, subdivision.clamp(4, 50));
    final hit = _cache.remove(key);
    if (hit != null) _cache[key] = hit;
    return hit;
  }

  static BhpMesh buildForSeed(int seed, {int subdivision = 32}) {
    final clamped = subdivision.clamp(4, 50);
    final key = Object.hash(seed, clamped);
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit;
      return hit;
    }
    final preset = pickPreset(math.Random(seed));
    final mesh = BhpMesh.build(preset, subdivision: clamped);
    _cache[key] = mesh;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    return mesh;
  }
}

/// Hermite 基矩阵 H（行主序写法，与 BHPMesh.kt 的 floatArrayOf 一一对应）。
const List<double> _kH = <double>[
  2, -2, 1, 1, //
  -3, 3, -2, -1,
  0, 0, 1, 0,
  1, 0, 0, 0,
];

/// H 的转置。
final List<double> _kHT = _transpose(_kH);

List<double> _transpose(List<double> m) {
  final out = List<double>.filled(16, 0);
  for (var i = 0; i < 4; i++) {
    for (var j = 0; j < 4; j++) {
      out[i * 4 + j] = m[j * 4 + i];
    }
  }
  return out;
}

/// 列主序 4x4 乘：out[i + j*4] = Σ_k a[i + k*4] * b[k + j*4]。
List<double> _mul(List<double> a, List<double> b) {
  final out = List<double>.filled(16, 0);
  for (var i = 0; i < 4; i++) {
    for (var j = 0; j < 4; j++) {
      var sum = 0.0;
      for (var k = 0; k < 4; k++) {
        sum += a[i + k * 4] * b[k + j * 4];
      }
      out[i + j * 4] = sum;
    }
  }
  return out;
}

/// acc = H_T * (mT * H)：把「四个角 + 两条切线」摊成一组多项式系数。
void _precompute(List<double> m, Float64List out) {
  final mT = _transpose(m);
  final temp = _mul(mT, _kH);
  final res = _mul(_kHT, temp);
  out.setAll(0, res);
}

/// 一次填一组系数：四个角值 + （只有 x/y 才有的）两条切向量。
///
/// 注意调用顺序：源码里第二个参数是 (patchX, patchY+1)、第三个是
/// (patchX+1, patchY)，也就是 p01 在 v 方向、p10 在 u 方向。矩阵里
/// out[0]/out[1]/out[4]/out[5] 的落位依赖这个顺序，别按参数名重新理解。
List<double> _coefficients(
  ControlPoint p00,
  ControlPoint p01,
  ControlPoint p10,
  ControlPoint p11,
  int axIdx,
) {
  final out = List<double>.filled(16, 0);

  final useY = axIdx == 1;
  final l00 = useY ? p00.y : p00.x;
  final l10 = useY ? p10.y : p10.x;
  final l01 = useY ? p01.y : p01.x;
  final l11 = useY ? p11.y : p11.x;

  out[0] = l00;
  out[1] = l01;
  out[4] = l10;
  out[5] = l11;

  if (axIdx <= 1) {
    final v00 = axIdx == 0 ? p00.vx : p00.vy;
    final v10 = axIdx == 0 ? p10.vx : p10.vy;
    final v01 = axIdx == 0 ? p01.vx : p01.vy;
    final v11 = axIdx == 0 ? p11.vx : p11.vy;
    final u00 = axIdx == 0 ? p00.ux : p00.uy;
    final u10 = axIdx == 0 ? p10.ux : p10.uy;
    final u01 = axIdx == 0 ? p01.ux : p01.uy;
    final u11 = axIdx == 0 ? p11.ux : p11.uy;

    out[2] = v00;
    out[3] = v01;
    out[6] = v10;
    out[7] = v11;
    out[8] = u00;
    out[9] = u01;
    out[12] = u10;
    out[13] = u11;
  }
  return out;
}
