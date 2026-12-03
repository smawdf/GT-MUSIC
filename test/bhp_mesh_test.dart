import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/mesh/bhp_mesh.dart';
import 'package:gt_listen/mesh/control_point_presets.dart';
import 'package:gt_listen/mesh/control_points.dart';
import 'package:gt_listen/ui/mesh_backdrop.dart';

double _x(BhpMesh m, int i) => m.positions[i * 2];
double _y(BhpMesh m, int i) => m.positions[i * 2 + 1];

void main() {
  group('控制点预设（转写自 ControlPoint.kt）', () {
    test('六组，尺寸与点数自洽', () {
      expect(kControlPointPresets, hasLength(6));
      final dims = kControlPointPresets
          .map((p) => <int>[p.width, p.height])
          .toList();
      expect(dims, <List<int>>[
        <int>[5, 5],
        <int>[4, 4],
        <int>[4, 4],
        <int>[5, 5],
        <int>[5, 5],
        <int>[5, 5],
      ]);
      for (final p in kControlPointPresets) {
        expect(p.conf, hasLength(p.length));
      }
    });

    test('每组四角都贴在 (-1,-1)..(1,1)', () {
      for (final p in kControlPointPresets) {
        ControlPointConf at(int cx, int cy) =>
            p.conf.firstWhere((c) => c.cx == cx && c.cy == cy);
        final corners = <ControlPointConf>[
          at(0, 0),
          at(p.width - 1, 0),
          at(0, p.height - 1),
          at(p.width - 1, p.height - 1),
        ];
        expect(corners[0].x, -1);
        expect(corners[0].y, -1);
        expect(corners[1].x, 1);
        expect(corners[1].y, -1);
        expect(corners[2].x, -1);
        expect(corners[2].y, 1);
        expect(corners[3].x, 1);
        expect(corners[3].y, 1);
      }
    });
  });

  group('BHP 网格求解', () {
    test('5x5 控制点 + 4 段细分 = 16x16 网格与 450 个三角形', () {
      final mesh = BhpMesh.build(kControlPointPresets[0], subdivision: 4);
      expect(mesh.gridW, 16);
      expect(mesh.gridH, 16);
      expect(mesh.vertexCount, 256);
      expect(mesh.indices.length, 15 * 15 * 6);
      expect(mesh.triangleCount, 450);
      expect(mesh.positions.length, 256 * 2);
      expect(mesh.textureCoords.length, 256 * 2);
    });

    test('四角顶点与预设四角重合，蒙皮没有把边界拉歪', () {
      final mesh = BhpMesh.build(kControlPointPresets[0], subdivision: 4);
      final last = mesh.gridW - 1;
      final bottom = mesh.gridH - 1;

      expect(_x(mesh, 0), closeTo(-1, 1e-6));
      expect(_y(mesh, 0), closeTo(-1, 1e-6));
      expect(_x(mesh, last), closeTo(1, 1e-6));
      expect(_y(mesh, last), closeTo(-1, 1e-6));
      expect(_x(mesh, bottom * mesh.gridW), closeTo(-1, 1e-6));
      expect(_y(mesh, bottom * mesh.gridW), closeTo(1, 1e-6));
      expect(_x(mesh, bottom * mesh.gridW + last), closeTo(1, 1e-6));
      expect(_y(mesh, bottom * mesh.gridW + last), closeTo(1, 1e-6));
    });

    test('全部顶点留在 [-1,1]，纹理坐标留在 [0,1]', () {
      for (var i = 0; i < kControlPointPresets.length; i++) {
        final mesh = BhpMesh.build(kControlPointPresets[i], subdivision: 6);
        for (var v = 0; v < mesh.vertexCount; v++) {
          expect(_x(mesh, v), inInclusiveRange(-1.0001, 1.0001));
          expect(_y(mesh, v), inInclusiveRange(-1.0001, 1.0001));
          expect(mesh.textureCoords[v * 2], inInclusiveRange(0, 1));
          expect(mesh.textureCoords[v * 2 + 1], inInclusiveRange(0, 1));
        }
      }
    });

    test('索引全部落在顶点范围内（Uint16 不会越界采样）', () {
      final mesh = BhpMesh.build(kControlPointPresets[3], subdivision: 8);
      for (final idx in mesh.indices) {
        expect(idx, lessThan(mesh.vertexCount));
      }
    });

    test('默认细分照源码 50（MeshSubdivisionKey），流速与亮度也锁死', () {
      expect(kMeshSubdivision, 50);
      expect(kMeshFlowSpeed, 0.25);
      expect(kMeshBrightness, 1.25);
      // 50 是钳位的上界，正好不越界。
      final mesh = BhpMesh.build(
        kControlPointPresets[0],
        subdivision: kMeshSubdivision,
      );
      expect(mesh.gridW, 4 * 50, reason: '5x5 控制点 = 4 个 patch，每 patch 50 段');
    });

    test('细分段数被钳到 [4,50]（源码 resetSubdivision 的口径）', () {
      final low = BhpMesh.build(kControlPointPresets[0], subdivision: 1);
      expect(low.gridW, 4 * 4, reason: '段数按 4 计，5x5 控制点即 4 个 patch x 4 段');
      final zero = BhpMesh.build(kControlPointPresets[0], subdivision: 0);
      expect(zero.gridW, low.gridW);
      final high = BhpMesh.build(kControlPointPresets[0], subdivision: 200);
      expect(high.gridW, 4 * 50);
    });

    test('三角形不出现反绕（缝上的零面积三角形是源码口径，允许存在）', () {
      final mesh = BhpMesh.build(kControlPointPresets[0], subdivision: 4);
      for (var t = 0; t < mesh.triangleCount; t++) {
        final a = mesh.indices[t * 3];
        final b = mesh.indices[t * 3 + 1];
        final c = mesh.indices[t * 3 + 2];
        final area =
            (_x(mesh, b) - _x(mesh, a)) * (_y(mesh, c) - _y(mesh, a)) -
            (_x(mesh, c) - _x(mesh, a)) * (_y(mesh, b) - _y(mesh, a));
        expect(area, greaterThanOrEqualTo(-1e-9), reason: '第 $t 个三角形反了');
      }
    });

    test('全部预设、各档细分都不自折叠（没有负面积三角形）', () {
      // 背景已经换成 GLSL 弥散流体（Issue #3），BhpMesh 只剩单测与旧的
      // control point 数据在用。但「直接调 BhpMesh 也不能翻面」这条底线要守住：
      // 手调的切线一旦过长，Hermite 曲线会在 patch 里打结，三角形翻负面积，
      // 画出来就是一块撕裂的黑三角。
      for (var p = 0; p < kControlPointPresets.length; p++) {
        for (final n in <int>[4, 6, 8, 12, 16, 24]) {
          final mesh = BhpMesh.build(kControlPointPresets[p], subdivision: n);
          var worst = 0.0;
          var bad = -1;
          for (var t = 0; t < mesh.triangleCount; t++) {
            final a = mesh.indices[t * 3];
            final b = mesh.indices[t * 3 + 1];
            final c = mesh.indices[t * 3 + 2];
            final area =
                (_x(mesh, b) - _x(mesh, a)) * (_y(mesh, c) - _y(mesh, a)) -
                (_x(mesh, c) - _x(mesh, a)) * (_y(mesh, b) - _y(mesh, a));
            // 1e-9 是数值噪声门限：缝上的零面积三角形会出现 -1e-18 这种
            // 数量级的负值，那是浮点残差，不是翻面。
            if (area < -1e-9 && area < worst) {
              worst = area;
              bad = t;
            }
          }
          expect(
            bad,
            -1,
            reason: '预设 $p 在 $n 段细分下第 $bad 个三角形折叠，面积 $worst',
          );
        }
      }
    });
  });

  group('预设选择与程序化生成', () {
    test('同一个种子给出同一组控制点', () {
      final a = BhpMesh.pickPreset(math.Random(7));
      final b = BhpMesh.pickPreset(math.Random(7));
      expect(a.length, b.length);
      for (var i = 0; i < a.conf.length; i++) {
        expect(a.conf[i].x, b.conf[i].x);
        expect(a.conf[i].y, b.conf[i].y);
      }
    });

    test('约 20% 的种子会走程序化生成（源码 0.8 阈值）', () {
      var generated = 0;
      const rounds = 500;
      for (var seed = 0; seed < rounds; seed++) {
        final preset = BhpMesh.pickPreset(math.Random(seed));
        final isBuiltin = kControlPointPresets.any((p) => identical(p, preset));
        if (!isBuiltin) generated++;
      }
      expect(generated / rounds, inInclusiveRange(0.14, 0.26));
    });

    test('程序化生成：边界点不动，内点落在合规范围', () {
      final preset = generateControlPoints(
        random: math.Random(3),
        width: 5,
        height: 5,
      );
      expect(preset.conf, hasLength(25));
      for (final c in preset.conf) {
        final onBorder = c.cx == 0 || c.cy == 0 || c.cx == 4 || c.cy == 4;
        if (onBorder) {
          expect(c.x, closeTo(-1 + c.cx * 0.5, 1e-9));
          expect(c.y, closeTo(-1 + c.cy * 0.5, 1e-9));
          expect(c.ur, 0);
          expect(c.vr, 0);
          expect(c.up, 1);
          expect(c.vp, 1);
        } else {
          expect(c.x, inInclusiveRange(-1, 1));
          expect(c.y, inInclusiveRange(-1, 1));
          expect(c.ur.abs(), lessThanOrEqualTo(60 * math.pi / 180 + 1e-9));
          expect(c.vr.abs(), lessThanOrEqualTo(60 * math.pi / 180 + 1e-9));
          expect(c.up, inInclusiveRange(0.8, 1.2));
          expect(c.vp, inInclusiveRange(0.8, 1.2));
        }
      }
    });

    test('切线：角度为 0 时 u 指 +x、v 指 +y，长度取 up/vp', () {
      final cp = ControlPoint(x: 0, y: 0, up: 2, vp: 3);
      expect(cp.ux, closeTo(2, 1e-9));
      expect(cp.uy, closeTo(0, 1e-9));
      expect(cp.vx, closeTo(0, 1e-9));
      expect(cp.vy, closeTo(3, 1e-9));

      final rotated = ControlPoint(x: 0, y: 0, ur: math.pi / 2);
      expect(rotated.ux, closeTo(0, 1e-9));
      expect(rotated.uy, closeTo(1, 1e-9));
    });
  });
}
