import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../cover_cache.dart';

/// 封面 → 32x32 纹理：流体背景的颜料。
///
/// 逐行转写 MeiloX 的 AlbumTextureProcessor.kt（16-66 行）。那六步看着像
/// 随手调色，实际是「把任意封面压成一块能糊在背景上的色浆」的最短路径：
///   1. 缩到 32x32（双线性）
///   2. 对比度 0.4 —— 先压平。封面上常有纯白标题和大块阴影，不压平会直接
///      在背景里留下一条硬边。
///   3. 饱和度 x3 —— 压平之后颜色会退成灰，这里补回来，而且只补色相。
///   4. 对比度 1.7 —— 再拉开一次，让颜色重新分出层次。
///   5. 亮度 0.75 —— 整体压暗，保证白字压上去还有 10:1。
///   6. stackBlur(2) x4 —— 四趟三角模糊，把 32x32 的块状痕迹抹掉。这一趟
///      是最关键的：不糊，网格插值出来的就是一张 32 格的马赛克。
///
/// 全流程在 float 里一次算完、中间不夹逼（源码注释「单趟 float 不中间
/// clamp」）—— 中间 clamp 会让高饱和封面在第三步之后再也拉不回来。
class AlbumTexture {
  AlbumTexture._(this.width, this.height, this.rgba);

  /// 纹理边长。32 是源码写死的：再大背景里也看不出，再小能看出格子。
  static const int defaultSize = 32;

  final int width;
  final int height;

  /// 每像素 4 字节，**alpha 恒 255**（背景不透明，透明度由外层控制）。
  final Uint8List rgba;

  /// 纹理平均感知亮度（0.0 = 纯黑，1.0 = 纯白），用于抑制白底/浅灰封面在
  /// 播放页背景上过曝，保证白色歌词与控键始终有清晰对比度。
  ///
  /// 只算一次（`late final` 惰性求值），之后 O(1) 直读：32×32 共 1024 个
  /// 像素，单趟循环即可，不需要额外存储。
  late final double averageLuminance = _computeAverageLuminance();

  double _computeAverageLuminance() {
    final n = width * height;
    if (n <= 0) return 0;
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      final o = i * 4;
      sum += 0.299 * rgba[o] + 0.587 * rgba[o + 1] + 0.114 * rgba[o + 2];
    }
    return (sum / n / 255.0).clamp(0.0, 1.0);
  }

  ui.Image? _image;

  /// 把任意尺寸的 RGBA 像素压成 [size]x[size] 的纹理。
  static AlbumTexture fromRgba(
    Uint8List src,
    int srcW,
    int srcH, {
    int size = defaultSize,
  }) {
    if (srcW <= 0 || srcH <= 0 || size <= 0) {
      throw ArgumentError('纹理尺寸非法：源 $srcW x $srcH → $size');
    }
    final n = size * size;
    final r = Float32List(n);
    final g = Float32List(n);
    final b = Float32List(n);

    _downscale(src, srcW, srcH, size, r, g, b);

    // 2-5 步：对比 0.4 → 饱和 3.0 → 对比 1.7 → 亮度 0.75，一趟算完。
    //
    // 每步都在 float 里算、**不在中间夹逼**（高饱和封面在第三步之后要能拉回来），
    // 但这一趟的出口必须先 clamp 再交给模糊：饱和度 ×3 + 对比 ×1.7 会把纯红推
    // 到 490 这种远超 255 的值，直接糊的话，255 以上的部分在相邻像素间连成一整片
    // 「超白」，最后一步 clamp 就把整片切成 255 的平顶 —— 平顶边缘就是那条看得到
    // 的色带硬悬崖（Issue #3）。
    for (var i = 0; i < n; i++) {
      var cr = r[i];
      var cg = g[i];
      var cb = b[i];

      cr = (cr - 128) * 0.4 + 128;
      cg = (cg - 128) * 0.4 + 128;
      cb = (cb - 128) * 0.4 + 128;

      final gray = cr * 0.3 + cg * 0.59 + cb * 0.11;
      cr = gray * -2.0 + cr * 3.0;
      cg = gray * -2.0 + cg * 3.0;
      cb = gray * -2.0 + cb * 3.0;

      cr = (cr - 128) * 1.7 + 128;
      cg = (cg - 128) * 1.7 + 128;
      cb = (cb - 128) * 1.7 + 128;

      r[i] = (cr * 0.75).clamp(0.0, 255.0);
      g[i] = (cg * 0.75).clamp(0.0, 255.0);
      b[i] = (cb * 0.75).clamp(0.0, 255.0);
    }

    // 第 6 步：两趟半径 1 的轻盒式模糊（有效窗口 5×5，等效 σ ≈ 1.15px）。
    //
    // 旧实现在 32×32 上跑了六趟半径 2 的模糊（有效窗口 25×25，几乎把整张
    // 小图平均成一块单色），进 shader 前色团反差就已经被抹平，怎么旋转都
    // 像静态底色。现在这里只抹掉像素格与 clamp 硬边，保留封面各区域鲜明
    // 的色块层次；大半径的「云雾融化」交给 ambient_flow.frag 的多点软采样
    // 在独立流动的 4 个图层上各自完成（更贴近 Apple Music 的管线顺序）。
    for (var pass = 0; pass < 2; pass++) {
      _boxBlur(r, g, b, size, 1, horizontal: true);
      _boxBlur(r, g, b, size, 1, horizontal: false);
    }

    final out = Uint8List(n * 4);
    for (var i = 0; i < n; i++) {
      out[i * 4] = r[i].round().clamp(0, 255);
      out[i * 4 + 1] = g[i].round().clamp(0, 255);
      out[i * 4 + 2] = b[i].round().clamp(0, 255);
      out[i * 4 + 3] = 255;
    }
    return AlbumTexture._(size, size, out);
  }

  /// 没有封面时用的 32x32 纯灰（源码编 0xFF808080 走同一条管线）。
  static AlbumTexture flatGray({int size = defaultSize, int value = 0x80}) {
    final out = Uint8List(size * size * 4);
    for (var i = 0; i < size * size; i++) {
      out[i * 4] = value;
      out[i * 4 + 1] = value;
      out[i * 4 + 2] = value;
      out[i * 4 + 3] = 255;
    }
    return AlbumTexture._(size, size, out);
  }

  /// 取某个 uv 处的颜色（ARGB int）。
  ///
  /// MIRROR 平铺 + 双线性 —— 与 ImageShader(TileMode.mirror) 的口径一致，
  /// 于是这条纯 Dart 采样可以当测试基线用（见 test/album_texture_test.dart）。
  int sampleArgb(double u, double v) {
    final fx = u * width - 0.5;
    final fy = v * height - 0.5;
    final ix = fx.floor();
    final iy = fy.floor();
    final tx = fx - ix;
    final ty = fy - iy;

    final c00 = _texel(ix, iy);
    final c10 = _texel(ix + 1, iy);
    final c01 = _texel(ix, iy + 1);
    final c11 = _texel(ix + 1, iy + 1);

    int lerp(int a, int b, double t) => (a + (b - a) * t).round();

    final rTop = lerp((c00 >> 16) & 0xFF, (c10 >> 16) & 0xFF, tx);
    final rBot = lerp((c01 >> 16) & 0xFF, (c11 >> 16) & 0xFF, tx);
    final gTop = lerp((c00 >> 8) & 0xFF, (c10 >> 8) & 0xFF, tx);
    final gBot = lerp((c01 >> 8) & 0xFF, (c11 >> 8) & 0xFF, tx);
    final bTop = lerp(c00 & 0xFF, c10 & 0xFF, tx);
    final bBot = lerp(c01 & 0xFF, c11 & 0xFF, tx);

    final r = lerp(rTop, rBot, ty);
    final g = lerp(gTop, gBot, ty);
    final b = lerp(bTop, bBot, ty);
    return (0xFF << 24) | (r << 16) | (g << 8) | b;
  }

  int _texel(int x, int y) {
    final px = _mirrorIndex(x, width);
    final py = _mirrorIndex(y, height);
    final i = (py * width + px) * 4;
    return (0xFF << 24) | (rgba[i] << 16) | (rgba[i + 1] << 8) | rgba[i + 2];
  }

  /// MIRROR 平铺的下标换算：周期 2n，后半段折回来。
  static int _mirrorIndex(int i, int n) {
    if (n <= 1) return 0;
    final period = 2 * n;
    var m = i % period;
    if (m < 0) m += period;
    return m < n ? m : period - 1 - m;
  }

  /// 已经解码好的 GPU 纹理（同步读取用，未生成时为 null）。
  ui.Image? get cachedImage => _image;

  /// 交给 drawVertices 的 ImageShader 用。
  Future<ui.Image> toImage() async {
    final cached = _image;
    if (cached != null) return cached;
    final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await descriptor.instantiateCodec();
    final frame = await codec.getNextFrame();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    _image = frame.image;
    return frame.image;
  }
}

/// 把任意尺寸的源像素盒式缩到 size x size（对应源码的 createScaledBitmap
/// 双线性；盒式在缩到 1/8 这种倍数时更干净，不会有双线性漏采样的噪点）。
void _downscale(
  Uint8List src,
  int srcW,
  int srcH,
  int size,
  Float32List r,
  Float32List g,
  Float32List b,
) {
  for (var y = 0; y < size; y++) {
    final y0 = (y * srcH ~/ size).clamp(0, srcH - 1);
    var y1 = ((y + 1) * srcH) ~/ size;
    if (y1 <= y0) y1 = y0 + 1;
    if (y1 > srcH) y1 = srcH;
    for (var x = 0; x < size; x++) {
      final x0 = (x * srcW ~/ size).clamp(0, srcW - 1);
      var x1 = ((x + 1) * srcW) ~/ size;
      if (x1 <= x0) x1 = x0 + 1;
      if (x1 > srcW) x1 = srcW;

      var sr = 0;
      var sg = 0;
      var sb = 0;
      var count = 0;
      for (var yy = y0; yy < y1; yy++) {
        for (var xx = x0; xx < x1; xx++) {
          final i = (yy * srcW + xx) * 4;
          sr += src[i];
          sg += src[i + 1];
          sb += src[i + 2];
          count++;
        }
      }
      final o = y * size + x;
      if (count == 0) {
        r[o] = 128;
        g[o] = 128;
        b[o] = 128;
      } else {
        r[o] = sr / count;
        g[o] = sg / count;
        b[o] = sb / count;
      }
    }
  }
}

/// 可分离盒式模糊，边界取钳制（与 stackBlur 的边缘处理同一种观感）。
void _boxBlur(
  Float32List r,
  Float32List g,
  Float32List b,
  int size,
  int radius, {
  required bool horizontal,
}) {
  final len = size * size;
  final or = Float32List(len);
  final og = Float32List(len);
  final ob = Float32List(len);
  final count = 2 * radius + 1;

  for (var line = 0; line < size; line++) {
    for (var pos = 0; pos < size; pos++) {
      var sr = 0.0;
      var sg = 0.0;
      var sb = 0.0;
      for (var k = -radius; k <= radius; k++) {
        final t = (pos + k).clamp(0, size - 1);
        final idx = horizontal ? line * size + t : t * size + line;
        sr += r[idx];
        sg += g[idx];
        sb += b[idx];
      }
      final o = horizontal ? line * size + pos : pos * size + line;
      or[o] = sr / count;
      og[o] = sg / count;
      ob[o] = sb / count;
    }
  }

  r.setAll(0, or);
  g.setAll(0, og);
  b.setAll(0, ob);
}

/// 色浆内存缓存：单张 32×32 RGBA 仅 4KB，缓存最近 8 首让播放页首帧零等待、
/// 不闪灰底，同时省去展开动画期间的磁盘读取与解码。
final Map<String, AlbumTexture> _textureCache = <String, AlbumTexture>{};
const int _kTextureCacheCap = 8;

String _textureCacheKey(String url, int size) => '$size|$url';

/// 同步查缓存：播放页展开第 0 帧直接取用。
AlbumTexture? cachedAlbumTexture(
  String url, {
  int size = AlbumTexture.defaultSize,
}) {
  if (url.isEmpty) return null;
  final key = _textureCacheKey(url, size);
  final hit = _textureCache.remove(key);
  if (hit != null) _textureCache[key] = hit;
  return hit;
}

void _rememberAlbumTexture(String url, int size, AlbumTexture texture) {
  if (url.isEmpty) return;
  final key = _textureCacheKey(url, size);
  _textureCache.remove(key);
  _textureCache[key] = texture;
  while (_textureCache.length > _kTextureCacheCap) {
    _textureCache.remove(_textureCache.keys.first);
  }
}

/// 测试专用：把一张已经建好的色浆直接塞进内存缓存，模拟「预热已经跑完」。
///
/// 只给 `test/now_playing_backdrop_test.dart` 用 —— 生产路径一律走
/// [loadAlbumTexture]，缓存永远由真实解码结果填充。
@visibleForTesting
void debugRememberAlbumTexture(String url, AlbumTexture texture) {
  _rememberAlbumTexture(url, texture.width, texture);
}

/// 跑完「下载 / 缓存 → 32x32 → 六步调色」整条链路。
///
/// 走 [CoverCache] 而不是自己发 HTTP：那一层已经把文件落到磁盘、带了
/// 网易云要的 UA、还做了失败冷却 —— 封面在别处（通知大图、封面卡）刚
/// 下过一次的话，这里直接读本地文件，不重复请求。
///
/// 拿不到图返回 null，调用方继续用旧的模糊光斑兜底，不要抛给 UI。
Future<AlbumTexture?> loadAlbumTexture(
  String url, {
  int size = AlbumTexture.defaultSize,
  Duration budget = const Duration(seconds: 4),
}) async {
  if (url.isEmpty) return AlbumTexture.flatGray(size: size);
  final cached = cachedAlbumTexture(url, size: size);
  if (cached != null) return cached;

  Uint8List? bytes;
  try {
    final path = await CoverCache.pathFor(url, budget: budget);
    if (path != null) bytes = await File(path).readAsBytes();
  } catch (e) {
    debugPrint('[色浆] 读封面缓存失败：$e');
  }
  if (bytes == null) {
    debugPrint('[色浆] 拿不到封面字节：$url');
    return null;
  }

  try {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: size,
      targetHeight: size,
    );
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    frame.image.dispose();
    codec.dispose();
    if (data == null) return null;
    final pixels = data.buffer.asUint8List();
    final texture = AlbumTexture.fromRgba(pixels, size, size, size: size);
    _rememberAlbumTexture(url, size, texture);
    return texture;
  } catch (e) {
    debugPrint('[色浆] 解码封面失败：$e');
    return null;
  }
}
