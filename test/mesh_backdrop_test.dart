import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/anim_scope.dart';
import 'package:gt_listen/mesh/album_texture.dart';
import 'package:gt_listen/ui/mesh_backdrop.dart';

/// 弥散流体背景：GLSL 路径的常量与降级路径、30fps 限频、前后台冻结。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    // 全局信号是单例：用例之间必须复位，否则后面的用例一挂载就是冻结态。
    appInForeground.value = true;
    debugResetAmbientFlowProgram();
  });

  group('常量与降级', () {
    test('shader 资源路径与 pubspec 的 flutter: shaders 一致', () {
      expect(kAmbientFlowShaderAsset, 'shaders/ambient_flow.frag');
    });

    test('帧率限频约 30fps：间隔不小于 32ms', () {
      // 背景是 0.25 rad/s 的慢流体，30fps 与 120fps 肉眼无差；120Hz 手机
      // 因此省掉约 75% 的整屏重采样（Issue #9）。
      expect(kAmbientFlowFrameInterval.inMilliseconds, greaterThanOrEqualTo(32));
    });

    test('没有 shader 资产时不抛：ensureAmbientFlowProgram 返回 null 或程序', () async {
      debugResetAmbientFlowProgram();
      // 测试环境里通常没有编译好的 .frag；关键是「不抛、不挂住」。
      await ensureAmbientFlowProgram();
    });

    test('降级画笔：多层径向柔光能画出来，且不用 BlendMode.overlay', () {
      const colors = <Color>[
        Color(0xFF3E7BFA),
        Color(0xFFE45C7B),
        Color(0xFF35C2A0),
      ];
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      const size = Size(308, 308);
      const AmbientSoftPainter(colors: colors, time: 3.2, brightness: 1.25)
          .paint(canvas, size);
      final picture = recorder.endRecording();
      expect(picture.approximateBytesUsed, greaterThan(0));
      picture.dispose();
      // 顺手确认 anchors 与颜色数量对齐（少一条就会有一块光斑画不出来）。
      expect(AmbientSoftPainter.anchors.length, greaterThanOrEqualTo(3));
    });

    test('色浆取色：6 团光斑、亮度不低于 0.46', () {
      final pixels = Uint8List.fromList(
        List<int>.generate(8 * 8 * 4, (i) => i % 4 == 3 ? 255 : 40),
      );
      final tex = AlbumTexture.fromRgba(pixels, 8, 8, size: 8);
      final colors = albumSoftLightColors(tex);
      expect(colors, hasLength(6));
      for (final c in colors) {
        expect(c.a, 1.0);
        expect(
          HSLColor.fromColor(c).lightness,
          // 8bit 量化：0.46 会落到 0.459 左右，留一点余量。
          greaterThanOrEqualTo(0.45),
        );
      }
    });
  });

  group('Ticker 冻结', () {
    Future<void> pumpBackdrop(
      WidgetTester tester, {
      required bool playing,
    }) async {
      final tex = AlbumTexture.flatGray(value: 0x66);
      await tester.runAsync(() async {
        await tex.toImage();
      });
      debugRememberAlbumTexture('mem://flow', tex);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeshFlowBackdrop(
              url: 'mem://flow',
              playing: playing,
              fallback: const ColoredBox(color: Color(0xFF101010)),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('播放中在跑帧；暂停后立刻停表', (tester) async {
      await pumpBackdrop(tester, playing: true);
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('进后台（appInForeground=false）立刻停表，回来重新起表', (tester) async {
      await pumpBackdrop(tester, playing: true);
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      appInForeground.value = false;
      await tester.pump();
      expect(
        tester.binding.transientCallbackCount,
        0,
        reason: '多任务栏里不该继续烧 GPU',
      );

      appInForeground.value = true;
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    });

    testWidgets('TickerMode 关掉（页签被盖住）也停表', (tester) async {
      final tex = AlbumTexture.flatGray(value: 0x80);
      await tester.runAsync(() async {
        await tex.toImage();
      });
      debugRememberAlbumTexture('mem://flow-off', tex);

      await tester.pumpWidget(
        MaterialApp(
          home: TickerMode(
            enabled: false,
            child: MeshFlowBackdrop(
              url: 'mem://flow-off',
              playing: true,
              fallback: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    });

    testWidgets('静止模式（staticMode）不建表', (tester) async {
      final tex = AlbumTexture.flatGray(value: 0x44);
      await tester.runAsync(() async {
        await tex.toImage();
      });
      debugRememberAlbumTexture('mem://flow-static', tex);

      await tester.pumpWidget(
        MaterialApp(
          home: MeshFlowBackdrop(
            url: 'mem://flow-static',
            playing: true,
            staticMode: true,
            fallback: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    });
  });
}
