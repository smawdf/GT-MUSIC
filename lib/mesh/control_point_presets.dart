// 由 MeiloX 的 ControlPoint.kt 逐条转写（CONTROL_POINT_PRESETS，6 组）。
// 数值原样保留：up/vp 是切线长度，ur/vr 已乘 D2R 折算成弧度。
// 生成方式：解析 Kotlin 源文件的 p(...) 调用，避免手抄错位；改预设请改源再生成。
//
// 注意：下面是**原始**数值（`_kRawPresets`）。对外的
// [kControlPointPresets] 是它们过一遍 [_sanitize] 的结果 —— 原值里有几处
// 切线长到 2.7、角度偏到 -56°，Hermite 曲面会在 patch 里打结（三角形翻负
// 面积，画出来是一块撕裂的黑三角）。详见文件末尾的说明。
// ignore_for_file: prefer_const_constructors

import 'dart:math' as math;

import 'control_points.dart';

const List<ControlPointPreset> _kRawPresets = <ControlPointPreset>[
  ControlPointPreset(5, 5, <ControlPointConf>[
    ControlPointConf(0, 0, -1.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 0, -0.5, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(2, 0, 0.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(3, 0, 0.5, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(4, 0, 1.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 1, -1.0, -0.5, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 1, -0.5, -0.5, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(2, 1, -0.005202968, -0.613142059, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(3, 1, 0.588422731, -0.399080511, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(4, 1, 1.0, -0.5, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 2, -1.0, 0.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 2, -0.421002467, -0.118950584, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(
      2,
      2,
      -0.101961342,
      -0.023812118,
      0.0,
      -0.820304748,
      0.629,
      0.849,
    ),
    ControlPointConf(3, 2, 0.402751257, -0.063453145, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(4, 2, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 3, -1.0, 0.5, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(
      1,
      3,
      0.068019585,
      0.520591325,
      -0.541052068,
      -0.785398163,
      1.0,
      1.0,
    ),
    ControlPointConf(
      2,
      3,
      0.214464691,
      0.293316101,
      0.104719755,
      -0.977384381,
      0.566,
      1.321,
    ),
    ControlPointConf(3, 3, 0.5, 0.5, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(4, 3, 1.0, 0.5, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 4, -1.0, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 4, -0.313783728, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(2, 4, 0.261536333, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(3, 4, 0.5, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(4, 4, 1.0, 1.0, 0.0, 0.0, 1.0, 1.0),
  ]),
  ControlPointPreset(4, 4, <ControlPointConf>[
    ControlPointConf(0, 0, -1.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 0, -0.333333333, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(2, 0, 0.333333333, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(3, 0, 1.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 1, -1.0, -0.044953999, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 1, -0.240561175, -0.22465999, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(2, 1, 0.334758886, -0.005312972, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(
      3,
      1,
      0.998992047,
      -0.338297602,
      0.13962634,
      0.0,
      0.566,
      1.792,
    ),
    ControlPointConf(0, 2, -1.0, 0.333333333, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 2, -0.342549731, -0.000027502, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(2, 2, 0.332143794, 0.198177635, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(3, 2, 1.0, 0.076611818, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 3, -1.0, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 3, -0.333333333, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(2, 3, 0.333333333, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(3, 3, 1.0, 1.0, 0.0, 0.0, 1.0, 1.0),
  ]),
  ControlPointPreset(4, 4, <ControlPointConf>[
    ControlPointConf(0, 0, -1.0, -1.0, 0.0, 0.0, 1.0, 2.075),
    ControlPointConf(1, 0, -0.333333333, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(2, 0, 0.333333333, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(3, 0, 1.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 1, -1.0, -0.454577949, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 1, -0.333333333, -0.333333333, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(
      2,
      1,
      0.088940314,
      -0.602571118,
      -0.558505361,
      0.785398163,
      1.0,
      1.0,
    ),
    ControlPointConf(3, 1, 1.0, -0.333333333, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 2, -1.0, -0.074024086, 0.017453293, 0.0, 1.0, 0.094),
    ControlPointConf(
      1,
      2,
      -0.271942269,
      0.097753699,
      0.436332313,
      -0.314159265,
      1.321,
      0.0,
    ),
    ControlPointConf(
      2,
      2,
      0.198774144,
      0.430738329,
      0.837758041,
      -0.698131701,
      0.755,
      0.975,
    ),
    ControlPointConf(3, 2, 1.0, 0.333333333, -0.645771823, 0.0, 1.0, 1.0),
    ControlPointConf(0, 3, -1.0, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 3, -0.333333333, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(
      2,
      3,
      0.512585086,
      1.0,
      -0.34906585,
      -0.314159265,
      0.0,
      1.604,
    ),
    ControlPointConf(3, 3, 1.0, 1.0, 0.0, 0.0, 1.0, 1.0),
  ]),
  ControlPointPreset(5, 5, <ControlPointConf>[
    ControlPointConf(0, 0, -1.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 0, -0.450195312, -1.0, 0.0, 0.959931089, 1.0, 2.075),
    ControlPointConf(2, 0, 0.1953125, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(3, 0, 0.458007812, -1.0, 0.0, -0.436332313, 1.0, 1.0),
    ControlPointConf(4, 0, 1.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 1, -1.0, -0.251447538, -0.27925268, 0.0, 2.327, 0.943),
    ControlPointConf(
      1,
      1,
      -0.55859375,
      -0.660932594,
      0.820304748,
      0.0,
      2.358,
      0.377,
    ),
    ControlPointConf(
      2,
      1,
      0.232421875,
      -0.524437576,
      -1.151917306,
      -0.436332313,
      1.855,
      1.164,
    ),
    ControlPointConf(3, 1, 0.685546875, -0.375370647, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(4, 1, 1.0, -0.66991253, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 2, -1.0, 0.035910397, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(
      1,
      2,
      -0.4921875,
      0.005378616,
      1.570796327,
      0.401425728,
      1.0,
      1.981,
    ),
    ControlPointConf(
      2,
      2,
      0.021484375,
      -0.136504364,
      0.0,
      0.733038286,
      1.0,
      1.0,
    ),
    ControlPointConf(
      3,
      2,
      0.4765625,
      0.059258229,
      -0.523598776,
      0.0,
      1.95,
      0.44,
    ),
    ControlPointConf(4, 2, 1.0, 0.251428848, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 3, -1.0, 0.696833646, -1.186823891, 0.0, 1.0, 0.786),
    ControlPointConf(
      1,
      3,
      -0.690429688,
      0.589074421,
      -1.186823891,
      0.0,
      1.0,
      1.0,
    ),
    ControlPointConf(
      2,
      3,
      0.184570312,
      0.387923867,
      1.064650844,
      0.0,
      1.0,
      1.0,
    ),
    ControlPointConf(
      3,
      3,
      0.60546875,
      0.463355325,
      -0.820304748,
      -1.029744259,
      0.849,
      1.73,
    ),
    ControlPointConf(4, 3, 1.0, 0.621402189, -0.575958653, 0.0, 0.377, 1.604),
    ControlPointConf(0, 4, -1.0, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 4, -0.5, 1.0, 0.0, -1.274090354, 1.0, 1.0),
    ControlPointConf(2, 4, -0.327148438, 1.0, 0.0, -0.41887902, 0.314, 2.704),
    ControlPointConf(3, 4, 0.5, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(4, 4, 1.0, 1.0, 0.0, 0.0, 1.0, 1.0),
  ]),
  ControlPointPreset(5, 5, <ControlPointConf>[
    ControlPointConf(0, 0, -1.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 0, -0.6393, -1.0, 0.0, 0.0, 1.0, 2.3884),
    ControlPointConf(2, 0, 0.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(3, 0, 0.5, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(4, 0, 1.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 1, -1.0, -0.2301, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 1, -0.6934, -0.331, 0.0, -0.7188, 1.0, 1.063),
    ControlPointConf(2, 1, -0.0082, -0.6814, -0.2583, 0.0, 1.0964, 1.0),
    ControlPointConf(3, 1, 0.5836, -0.531, 0.7029, 0.0, 1.5466, 1.0),
    ControlPointConf(4, 1, 1.0, -0.6407, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 2, -1.0, 0.2973, 0.0, 0.0, 1.8352, 1.0),
    ControlPointConf(1, 2, -0.4082, 0.0602, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(2, 2, -0.1803, -0.3646, -0.2998, 0.0, 1.1513, 1.0),
    ControlPointConf(3, 2, 0.477, -0.1027, 0.8903, -0.1882, 1.0807, 0.8551),
    ControlPointConf(4, 2, 1.0, -0.2973, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 3, -1.0, 0.7628, 0.0, 0.0, 2.3868, 1.0),
    ControlPointConf(1, 3, -0.2525, 0.4814, -0.8406, -1.6199, 1.4093, 1.2215),
    ControlPointConf(2, 3, 0.3607, 0.2814, -1.0713, -0.0529, 1.0025, 0.7611),
    ControlPointConf(3, 3, 0.4885, 0.623, 0.0, 0.8184, 1.0, 1.2876),
    ControlPointConf(4, 3, 1.0, 0.5, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 4, -1.0, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 4, -0.4033, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(2, 4, 0.2672, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(3, 4, 0.5967, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(4, 4, 1.0, 1.0, 0.0, 0.0, 1.0, 1.0),
  ]),
  ControlPointPreset(5, 5, <ControlPointConf>[
    ControlPointConf(0, 0, -1.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 0, -0.2197, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(2, 0, 0.0197, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(3, 0, 0.8033, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(4, 0, 1.0, -1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 1, -1.0, -0.5451, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 1, -0.4885, -0.4035, -1.0246, -0.2268, 1.1936, 0.8005),
    ControlPointConf(2, 1, -0.1213, -0.2867, 0.0, -0.6981, 1.0, 0.809),
    ControlPointConf(3, 1, 0.3246, -0.5628, 0.0, -1.2188, 1.0, 1.044),
    ControlPointConf(4, 1, 1.0, -0.3292, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 2, -1.0, 0.1416, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 2, -0.341, -0.0142, 0.0, -0.4004, 1.0, 1.1293),
    ControlPointConf(2, 2, -0.0393, -0.023, 0.2915, -0.373, 1.044, 0.9879),
    ControlPointConf(3, 2, 0.3148, -0.0673, -0.7853, -0.8962, 1.4709, 1.0247),
    ControlPointConf(4, 2, 1.0, 0.1912, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 3, -1.0, 0.5, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 3, -0.2689, 0.2743, 0.3404, -0.5248, 1.0184, 0.4391),
    ControlPointConf(2, 3, 0.0721, 0.269, 0.5302, 0.1244, 0.6723, 0.3225),
    ControlPointConf(3, 3, 0.4148, 0.3894, -0.6977, -0.6783, 0.8094, 0.9247),
    ControlPointConf(4, 3, 1.0, 0.446, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(0, 4, -1.0, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(1, 4, -0.7311, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(2, 4, 0.323, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(3, 4, 0.6393, 1.0, 0.0, 0.0, 1.0, 1.0),
    ControlPointConf(4, 4, 1.0, 1.0, 0.0, 0.0, 1.0, 1.0),
  ]),
];

/// 手调预设的**安全版**：位置向规整网格收 15%，切线长度夹进 [0.2, 0.6]，
/// 切线角度夹进 ±40°。
///
/// 为什么必须收：原值里有 `up=2.3884`、`vr=-56°` 这种极端切线，还有几个控制点
/// 被噪声推到邻居连线的另一侧（预设 4 的 `(2,3)` 就落在另外三个角围成的三角形
/// 内部）。Hermite 曲面在这两种情况下都会「打结」—— 同一块 patch 里出现负面积
/// 三角形，`drawVertices` 画出来就是一条撕裂的黑边/黑三角。实测：原值下预设 0
/// 与预设 4 在 6~24 段细分都有折叠；收 15% + 夹切线之后，六组预设从 4 段到 32
/// 段细分全部干净（见 `test/bhp_mesh_test.dart`）。
///
/// 位置只收 15%（不是重排）：四角恒为 (±1, ±1)、四条边上的点也贴在边上，
/// 鼓包的位置与朝向仍是设计师调的那一套，只是幅度柔和了一点。
/// 背景本身已经换成 GLSL 弥散流体（Issue #3），这张网格只剩单测与旧的
/// 控制点数据在用 —— 所以「绝不折叠」比「一比一还原 MeiloX 的鼓包」更重要。
final List<ControlPointPreset> kControlPointPresets = _sanitizePresets();

/// 位置保留比例：0.85 = 把内点朝规整网格拉回 15%。
const double _kGridKeep = 0.85;

/// 切线长度（`up` / `vp`）的上下界。
const double _kTangentMin = 0.2;
const double _kTangentMax = 0.6;

/// 切线角度（`ur` / `vr`）的绝对值上限：40°。
const double _kTangentMaxAngle = 40 * math.pi / 180;

List<ControlPointPreset> _sanitizePresets() {
  return <ControlPointPreset>[
    for (final preset in _kRawPresets)
      ControlPointPreset(preset.width, preset.height, <ControlPointConf>[
        for (final c in preset.conf) _sanitizeConf(c, preset.width, preset.height),
      ]),
  ];
}

ControlPointConf _sanitizeConf(ControlPointConf c, int width, int height) {
  final onLeftRight = c.cx == 0 || c.cx == width - 1;
  final onTopBottom = c.cy == 0 || c.cy == height - 1;

  var ur = c.ur.clamp(-_kTangentMaxAngle, _kTangentMaxAngle);
  var vr = c.vr.clamp(-_kTangentMaxAngle, _kTangentMaxAngle);
  var up = c.up.clamp(_kTangentMin, _kTangentMax);
  var vp = c.vp.clamp(_kTangentMin, _kTangentMax);

  // 边界上的切线只许**沿着边界**走：
  //
  // * 左右两列：u 切线是跨过边界的那一条，长度归零；v 切线转正（vr = 0），
  //   贴着竖直边往下走。否则一条带负角度的 v 切线会把边上的点推到 x > 1；
  // * 上下两行同理（v 归零、u 转正），否则底边的 v 切线朝外，能把整条边
  //   顶到 y = 1.0068。
  //
  // 四角同时属于两条边，于是两个切向量都归零 —— 角落依旧钉在 (±1, ±1)。
  if (onLeftRight) {
    up = 0;
    vr = 0;
  }
  if (onTopBottom) {
    vp = 0;
    ur = 0;
  }

  return ControlPointConf(
    c.cx,
    c.cy,
    _relax(c.cx, width) * (1 - _kGridKeep) + c.x * _kGridKeep,
    _relax(c.cy, height) * (1 - _kGridKeep) + c.y * _kGridKeep,
    ur,
    vr,
    up,
    vp,
  );
}

/// 规整网格在 `[-1,1]` 上的坐标（`i` 从 0 到 `count-1`）。
double _relax(int i, int count) => count <= 1 ? 0.0 : i / (count - 1) * 2 - 1;
