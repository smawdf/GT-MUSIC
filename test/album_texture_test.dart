import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/mesh/album_texture.dart';

/// 造一张 [w]x[h] 的源图，[color] 返回 (r,g,b)。
///
/// 刻意不走 loadAlbumTexture：那条路要读磁盘缓存与真解码，单测里只测调色数学。
Uint8List _source(int w, int h, List<int> Function(int x, int y) color) {
  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final c = color(x, y);
      final i = (y * w + x) * 4;
      out[i] = c[0];
      out[i + 1] = c[1];
      out[i + 2] = c[2];
      out[i + 3] = 255;
    }
  }
  return out;
}

void main() {
  group('封面 → 32x32 色浆', () {
    test('中灰在对比与饱和两步里都是不动点，只剩亮度 0.75 生效', () {
      // 128 → 对比 0.4：(128-128)*0.4+128 = 128
      //     → 饱和 3.0：gray = 128，c = 128*(-2) + 128*3 = 128（灰是饱和的恒定点）
      //     → 对比 1.7：(128-128)*1.7+128 = 128
      //     → 亮度 0.75：96
      // 这条断言把「六步里哪几步对纯灰无效」钉死：将来谁改了系数，这里会先红。
      final tex = AlbumTexture.fromRgba(
        _source(8, 8, (x, y) => <int>[128, 128, 128]),
        8,
        8,
        size: 8,
      );
      final argb = tex.sampleArgb(0.5, 0.5);
      expect((argb >> 16) & 0xFF, 96);
      expect((argb >> 8) & 0xFF, 96);
      expect(argb & 0xFF, 96);
    });

    test('主色相被放大、副色相被压死（饱和 3.0 的作用）', () {
      final tex = AlbumTexture.fromRgba(
        _source(8, 8, (x, y) => <int>[200, 60, 60]),
        8,
        8,
        size: 8,
      );
      final argb = tex.sampleArgb(0.5, 0.5);
      final r = (argb >> 16) & 0xFF;
      final g = (argb >> 8) & 0xFF;
      final b = argb & 0xFF;
      expect(r, greaterThan(200));
      expect(g, lessThan(60));
      expect(r - g, greaterThan(150), reason: '红绿差要拉开，否则背景就是一团灰');
      expect(b, g, reason: '源图 g 与 b 相等，管线里也没区别对待');
    });

    test('亮度步把整体压到 75% 以下', () {
      // 源图纯白：对比 0.4 后 179.2，饱和不变，对比 1.7 后 215.0，亮度 0.75 → 161
      final tex = AlbumTexture.fromRgba(
        _source(8, 8, (x, y) => <int>[255, 255, 255]),
        8,
        8,
        size: 8,
      );
      final argb = tex.sampleArgb(0.5, 0.5);
      expect((argb >> 16) & 0xFF, inInclusiveRange(140, 190));
    });

    test('尺寸: 输出边长就是 size，alpha 恒 255', () {
      final tex = AlbumTexture.fromRgba(
        _source(64, 64, (x, y) => <int>[10, 20, 30]),
        64,
        64,
        size: 16,
      );
      expect(tex.width, 16);
      expect(tex.height, 16);
      expect(tex.rgba.length, 16 * 16 * 4);
      for (var i = 3; i < tex.rgba.length; i += 4) {
        expect(tex.rgba[i], 255);
      }
    });

    test('左右分半的源图仍然左暗右亮（盒式降采样没把方向搞反）', () {
      final tex = AlbumTexture.fromRgba(
        _source(
          32,
          32,
          (x, y) => x < 16 ? <int>[0, 0, 0] : <int>[255, 255, 255],
        ),
        32,
        32,
        size: 8,
      );
      final left = tex.sampleArgb(0.06, 0.5) & 0xFF;
      final right = tex.sampleArgb(0.94, 0.5) & 0xFF;
      expect(right, greaterThan(left + 60));
    });

    test('非法尺寸直接抛，不做静默降级', () {
      expect(
        () => AlbumTexture.fromRgba(Uint8List(4), 0, 1),
        throwsArgumentError,
      );
    });
  });

  group('采样与镜像平铺', () {
    test('flatGray 原样保留，不跑调色管线', () {
      final tex = AlbumTexture.flatGray(size: 4);
      expect(tex.sampleArgb(0.5, 0.5), 0xFF808080);
      expect(tex.sampleArgb(0.0, 0.0), 0xFF808080);
    });

    test('镜像：u 与 -u 取到同一个颜色', () {
      // 左亮右暗，非对称，才能测出镜像到底有没有做
      final tex = AlbumTexture.fromRgba(
        _source(
          8,
          8,
          (x, y) => x < 4 ? <int>[240, 240, 240] : <int>[20, 20, 20],
        ),
        8,
        8,
        size: 8,
      );
      for (final u in <double>[0.1, 0.25, 0.42]) {
        final a = tex.sampleArgb(u, 0.5);
        final b = tex.sampleArgb(-u, 0.5);
        expect(
          ((a >> 8) & 0xFF) - ((b >> 8) & 0xFF),
          inInclusiveRange(-2, 2),
          reason: 'u=$u',
        );
      }
    });

    test('越界 uv 不抛异常，且落在 [0,255]', () {
      final tex = AlbumTexture.flatGray(size: 8);
      for (final uv in <double>[-5.0, -1.0, 0.0, 3.7, 9.0]) {
        final argb = tex.sampleArgb(uv, uv);
        expect(argb, inInclusiveRange(0xFF000000, 0xFFFFFFFF));
      }
    });
  });
}
