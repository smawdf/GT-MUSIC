import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'cover_cache.dart';
import 'models.dart';

/// 封面取色。算法与 web 版 `pickColors()` 同式 ——
/// 分桶 / 过滤 / 打分 / 三档公式全靠同一份常量，改一边必须改另一边，
/// 否则离线兜底色与实时采样色会不一致，切书时出现一次可见跳色。
///
/// 多色系：把所有色相桶按分数排序，贪心取最多 3 个**色相互不相同**
/// （间隔 ≥40°）的主色桶 → 主色系 / 第二色系 / 第三色系。
/// 封面只有一族色相时次色系为 null，氛围层回落单色系（与旧外观一致）。
///
/// 每族色系的三档推导（三档都基于**同一个原始 s**，不得逐级覆写）：
///   base   s=clamp(s*0.42, 0.055, 0.130) v=0.982
///   deep   s=clamp(s*0.45, 0.090, 0.185) v=0.955
///   accent s=clamp(s*2.60, 0.680, 0.800) v=0.895
/// 定标自 GTMusic 实机取色：底 #FDF0E8(s0.083 v0.992) / 渐变末 #F5D9C8(s0.184
/// v0.961) / 强调 #E8395A(s0.754 v0.910)。即「纸感亮底 + 高饱和强调」配比。
/// 第二/第三色系同一套公式但**放宽一档**（base s*0.62 clamp .105-.26、
/// deep s*0.72 clamp .165-.34），否则压在暖白底上会和主色系糊成同一种浅灰。
/// 取色请求用的 UA。不是争风吃醋的伪装：源站按 UA 判「是不是真实客户端」，
/// Dart 默认 UA 直接 403（见 [CoverSampler.fromUrl] 里的实测记录）。
const String _kCoverUserAgent =
    'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

class CoverSampler {
  static const int side = 64;

  /// 夹取到 [lo, hi]。
  static double _clamp(double v, double lo, double hi) =>
      v < lo ? lo : (v > hi ? hi : v);

  /// RGB(0-255) → [h(0-360), s(0-1), v(0-1)]。
  static List<double> rgb2hsv(int r, int g, int b) {
    final rf = r / 255.0, gf = g / 255.0, bf = b / 255.0;
    final mx = math.max(rf, math.max(gf, bf));
    final mn = math.min(rf, math.min(gf, bf));
    final d = mx - mn;
    var h = 0.0;
    if (d != 0) {
      if (mx == rf) {
        h = ((gf - bf) / d) % 6;
      } else if (mx == gf) {
        h = (bf - rf) / d + 2;
      } else {
        h = (rf - gf) / d + 4;
      }
      h *= 60;
      if (h < 0) h += 360;
    }
    return [h, mx == 0 ? 0.0 : d / mx, mx];
  }

  /// [h,s,v] → RGB(0-255)。
  static List<int> hsv2rgb(double h, double s, double v) {
    h = ((h % 360) + 360) % 360;
    final c = v * s;
    final x = c * (1 - ((h / 60) % 2 - 1).abs());
    final m = v - c;
    double r, g, b;
    if (h < 60) {
      r = c;
      g = x;
      b = 0;
    } else if (h < 120) {
      r = x;
      g = c;
      b = 0;
    } else if (h < 180) {
      r = 0;
      g = c;
      b = x;
    } else if (h < 240) {
      r = 0;
      g = x;
      b = c;
    } else if (h < 300) {
      r = x;
      g = 0;
      b = c;
    } else {
      r = c;
      g = 0;
      b = x;
    }
    return [
      ((r + m) * 255).round(),
      ((g + m) * 255).round(),
      ((b + m) * 255).round(),
    ];
  }

  static Color _fromHsv(double h, double s, double v) {
    final rgb = hsv2rgb(h, s, v);
    return Color.fromARGB(255, rgb[0], rgb[1], rgb[2]);
  }

  /// RGBA 字节流（side×side）→ 三色。无有效像素时返回 null（调用方回落）。
  static CoverPalette? pick(Uint8List rgba) {
    // key → [rSum, gSum, bSum, count, sSum]
    final acc = <int, List<double>>{};
    for (var i = 0; i + 3 < rgba.length; i += 4) {
      final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
      final hsv = rgb2hsv(r, g, b);
      final h = hsv[0], s = hsv[1], v = hsv[2];
      // 剔封面边框、白底、灰字
      if (v < 0.12 || v > 0.97 || s < 0.10) continue;
      final k = (h ~/ 15) * 10000 + (s * 4).floor() * 100 + (v * 3).floor();
      final e = acc.putIfAbsent(k, () => [0, 0, 0, 0, 0]);
      e[0] += r;
      e[1] += g;
      e[2] += b;
      e[3] += 1;
      e[4] += s;
    }
    if (acc.isEmpty) return null;

    // 每个桶按分数降序排队：[score, hue, sat]
    final scored = <List<double>>[];
    for (final e in acc.values) {
      final n = e[3];
      if (n == 0) continue;
      final hsv = rgb2hsv(
        (e[0] / n).round(),
        (e[1] / n).round(),
        (e[2] / n).round(),
      );
      scored.add([n * (1 + e[4] / n), hsv[0], hsv[1]]);
    }
    if (scored.isEmpty) return null;
    scored.sort((a, b) => b[0].compareTo(a[0]));

    // 取最多 3 族「色相互不相同」的主色桶：主色系 + 第二 + 第三。
    // 间隔 <_hueGap 视为同一族（同色相的不同明度/饱和桶不再重复占位）。
    final fams = <List<double>>[];
    for (final cand in scored) {
      if (fams.length >= 3) break;
      if (fams.every((f) => _hueGap2(f[1], cand[1]) >= _hueGap)) fams.add(cand);
    }
    if (fams.isEmpty) return null;

    final f1 = fams[0];
    final f2 = fams.length > 1 ? fams[1] : null;
    final f3 = fams.length > 2 ? fams[2] : null;

    return CoverPalette(
      base: _tierBase(f1),
      deep: _tierDeep(f1),
      accent: _tierAccent(f1),
      base2: f2 == null ? null : _tierBase2(f2),
      deep2: f2 == null ? null : _tierDeep2(f2),
      accent2: f2 == null ? null : _tierAccent(f2),
      base3: f3 == null ? null : _tierBase2(f3),
      deep3: f3 == null ? null : _tierDeep2(f3),
      accent3: f3 == null ? null : _tierAccent(f3),
    );
  }

  /// 次色系与主色系的最小色相间隔（度）。低于它按"同一族"处理。
  static const double _hueGap = 40.0;

  /// 色相环上的最短距离。
  static double _hueGap2(double a, double b) {
    final d = (a - b).abs() % 360;
    return d > 180 ? 360 - d : d;
  }

  static Color _tierBase(List<double> f) =>
      _fromHsv(f[1], _clamp(f[2] * 0.42, 0.055, 0.130), 0.982);

  static Color _tierDeep(List<double> f) =>
      _fromHsv(f[1], _clamp(f[2] * 0.45, 0.090, 0.185), 0.955);

  static Color _tierAccent(List<double> f) =>
      _fromHsv(f[1], _clamp(f[2] * 2.60, 0.680, 0.800), 0.895);

  // 第二/第三色系用更宽的饱和带：主色系的 clamp 是按 GTMusic 标定的"纸感亮底"，
  // 压得很淡（s 0.055-0.13）。次色系若沿用同一档，叠在暖白底上会和主色系糊成
  // 同一种浅灰 —— 也就是用户说的"清一色"。所以次色系刻意提高一档饱和度，
  // 让它作为**可辨认的第二色**存在，同时不参与底栏玻璃的主色身份。
  static Color _tierBase2(List<double> f) =>
      _fromHsv(f[1], _clamp(f[2] * 0.62, 0.105, 0.260), 0.978);

  static Color _tierDeep2(List<double> f) =>
      _fromHsv(f[1], _clamp(f[2] * 0.72, 0.165, 0.340), 0.948);

  /// 同一张封面在一次会话里会被反复取色（换歌回来、进出详情页）：结果小于
  /// 一颗像素的成本，留一份省掉重复下载与解码。失败不缓存，下次还能重试。
  ///
  /// 容量与 [_rgbaCap] 同档、按最近最少使用淘汰。以前是无界 Map ——
  /// [_rgbaCache] 有 LRU，这两个 memo 没有，连着换几百首之后只增不减。
  static const int _memoCap = 48;
  static final Map<String, CoverPalette> _paletteMemo = {};

  /// 命中即把该键提到队尾（Dart 的 Map 保持插入顺序，队首就是最久未用）。
  static T? _lruGet<T>(Map<String, T> memo, String url) {
    final v = memo.remove(url);
    if (v == null) return null;
    memo[url] = v;
    return v;
  }

  static void _lruPut<T>(Map<String, T> memo, String url, T value) {
    memo.remove(url);
    memo[url] = value;
    while (memo.length > _memoCap) {
      memo.remove(memo.keys.first);
    }
  }

  /// 同步窥视已经算过的色板：不下载、不改变 LRU 顺序。
  ///
  /// 切歌第 0 帧用它判断「这首歌的颜色是不是已经在手上」—— 命中就直接用，
  /// 没命中就沿用上一首的颜色等 [fromUrl] 回来，绝不先闪一帧兜底朱红。
  static CoverPalette? peekMemo(String url) =>
      url.isEmpty ? null : _paletteMemo[url];

  /// 下载并缩到 64² 后取色。任何失败返回 null，由调用方回落离线 palette。
  static Future<CoverPalette?> fromUrl(String url) async {
    if (url.isEmpty) return null;
    final memo = _lruGet(_paletteMemo, url);
    if (memo != null) return memo;
    final rgba = await _sampleRgbaCached(url);
    final p = rgba == null ? null : pick(rgba);
    if (p != null) _lruPut(_paletteMemo, url, p);
    return p;
  }

  /// 主色的「原样平均值」—— 专供整页取色背景（歌手页那种铺满屏的底色）。
  ///
  /// 与 [pick] 的分工：pick 输出的是按纸感亮底标定过的三档（v 0.95+），
  /// 拿去铺整页会白得压不住白字；这里只回答「这张图是什么主色」，
  /// 明度与饱和度由调用方按版面重新定标（见 ArtistPage 的 _toneOf）。
  static Color? dominantOf(Uint8List rgba) {
    final acc = <int, List<double>>{};
    for (var i = 0; i + 3 < rgba.length; i += 4) {
      final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
      final hsv = rgb2hsv(r, g, b);
      // 剔纯黑纯白与灰字：它们进不了「这张图是什么颜色」的答案。
      if (hsv[2] < 0.12 || hsv[2] > 0.97) continue;
      if (hsv[1] < 0.08) continue;
      final k = (hsv[0] ~/ 15) * 10000 + (hsv[1] * 4).floor() * 100;
      final e = acc.putIfAbsent(k, () => [0, 0, 0, 0]);
      e[0] += r;
      e[1] += g;
      e[2] += b;
      e[3] += 1;
    }
    if (acc.isEmpty) return null;
    List<double>? best;
    for (final e in acc.values) {
      if (e[3] < 4) continue;
      if (best == null || e[3] > best[3]) best = e;
    }
    if (best == null) return null;
    final n = best[3];
    return Color.fromARGB(
      255,
      (best[0] / n).round(),
      (best[1] / n).round(),
      (best[2] / n).round(),
    );
  }

  /// 采样用的共享 HTTP 客户端：连一条长连接池，靠 keep-alive 省掉每次都重来
  /// 的 DNS + TLS 握手（真机实测首次 2.9s、复用后 1.2s，差的 1.7s 全在这）。
  /// 只用不关：它是进程级缓存层的一部分，跟着 App 生命周期走。
  static final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 7)
    ..maxConnectionsPerHost = 8;

  /// 64² 的 RGBA 原始字节（16KB/张），LRU 上限 48 张 ≈ 768KB。
  static final Map<String, Uint8List> _rgbaCache = {};
  static final List<String> _rgbaOrder = [];
  static final Map<String, Future<Uint8List?>> _rgbaInflight = {};
  static const int _rgbaCap = 48;

  /// 采样结果缓存 + 并发去重：同一张封面在换歌 / 进出详情时会被连着问几次，
  /// 只允许真正下/解一次。
  static Future<Uint8List?> _sampleRgbaCached(String url) {
    final hit = _rgbaCache[url];
    if (hit != null) return Future<Uint8List?>.value(hit);
    final running = _rgbaInflight[url];
    if (running != null) return running;
    final fut = sampleRgba(url);
    _rgbaInflight[url] = fut;
    fut.whenComplete(() => _rgbaInflight.remove(url));
    fut.then((v) {
      if (v == null) return;
      _rgbaCache[url] = v;
      _rgbaOrder.add(url);
      while (_rgbaOrder.length > _rgbaCap) {
        _rgbaCache.remove(_rgbaOrder.removeAt(0));
      }
    });
    return fut;
  }

  /// 下载并缩到 [side]² 的 RGBA 原始字节；失败（含 403 / 超时）返回 null。
  ///
  /// 先看 [CoverCache] 的磁盘缓存：通知大图、色浆、底部取色都读同一份文件，
  /// 封面在别处刚下过一次时这里直接读盘，不再为「取一个颜色」重复下一遍整图。
  static Future<Uint8List?> sampleRgba(String url) async {
    if (url.isEmpty) return null;
    try {
      final cachedPath = await CoverCache.pathFor(
        url,
        // 给足下载时间：超时后底层仍会继续下并落盘，下一次就能直接命中；
        // 这里多等一下，通常就能省掉后面那次直连重复下载。
        budget: const Duration(seconds: 4),
      );
      Uint8List? bytes;
      if (cachedPath != null) {
        try {
          bytes = await File(cachedPath).readAsBytes();
        } catch (_) {
          bytes = null;
        }
      }
      if (bytes == null) {
        final req = await _client.getUrl(Uri.parse(url));
        // 网易云的图片 CDN（p1/p2.music.126.net）按 UA 拦人：Dart 默认的
        // `Dart/3.x (dart:io)` 一律 403，带浏览器 UA 才给 200。
        // 2026-10-29 实机踩到：底栏染色一直是兜底的朱红 —— 采样全程 403，
        // 而失败被 catch 吞成了 null（= 回落 fallback），看着像「颜色不跟随」。
        req.headers.set(HttpHeaders.userAgentHeader, _kCoverUserAgent);
        req.headers.set(HttpHeaders.refererHeader, 'https://music.163.com/');
        final resp = await req.close().timeout(const Duration(seconds: 7));
        if (resp.statusCode != 200) return null;
        final builder = BytesBuilder(copy: false);
        await for (final chunk in resp) {
          builder.add(chunk);
        }
        bytes = builder.takeBytes();
      }
      if (bytes.isEmpty) return null;

      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: side,
        targetHeight: side,
        allowUpscaling: false,
      );
      final frame = await codec.getNextFrame();
      final img = frame.image;
      final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      img.dispose();
      codec.dispose();
      if (bd == null) return null;
      return bd.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  static final Map<String, Color> _domMemo = {};

  /// 只问主色（不给整页取色之外的任何用途）。
  static Future<Color?> dominantFromUrl(String url) async {
    if (url.isEmpty) return null;
    final memo = _lruGet(_domMemo, url);
    if (memo != null) return memo;
    final rgba = await _sampleRgbaCached(url);
    final c = rgba == null ? null : dominantOf(rgba);
    if (c != null) _lruPut(_domMemo, url, c);
    return c;
  }
}
