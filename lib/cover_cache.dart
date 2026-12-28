import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'audio_cache.dart' show CacheUsage;

/// 通知 / 锁屏 / 超级岛左侧的大图（largeIcon）只吃本地文件。
///
/// audio_service 的 Java 侧只解码 file:// 路径与 content:// URI
/// （third_party/audio_service/android/src/main/java/com/ryanheise/audioservice/AudioService.java:187-259，
/// 非 content 分支走 BitmapFactory.decodeFile(artUri.getPath())）；http(s) 的
/// artUri 要先在 Dart 侧下载成缓存文件（audio_service.dart:1029-1080 的
/// _observeMediaItem 塞 extras['artCacheFile']）。那一步失败或没赶上时
/// artCacheFile 是 null，通知就没有 largeIcon，HyperOS 回退到应用图标 ——
/// 而我们的应用图标是白底圆角卡，于是通知和超级岛左侧都露出一块白。
/// 这里自己先把封面落到缓存目录，交给通知的永远是已经存在的本地文件。
class CoverCache {
  CoverCache._();

  /// 已确认可用的 url -> 本地路径。
  static final Map<String, String> _hits = {};

  /// 刚失败过的 url -> 失败时刻（一分钟内不重复下载，避免换源重试时反复等）。
  static final Map<String, DateTime> _misses = {};

  /// 最近一次确认 [_hits] 里的文件还在的时刻。60 秒内不再对同一路径 stat，
  /// 让通知/锁屏/切歌这些热路径只读内存表。
  static final Map<String, DateTime> _verifiedAt = {};

  static const Duration _missCooldown = Duration(minutes: 1);

  static const Duration _hitVerifyTtl = Duration(seconds: 60);

  /// 缓存根目录（通知大图 / 锁屏 / 超级岛左侧那枚方图）。
  static Directory get _dir =>
      _dirOverride ?? Directory('${Directory.systemTemp.path}/gt_covers');

  static Directory? _dirOverride;

  /// 测试专用：把封面缓存根目录换掉（同 [AudioCache.useDirectory] 的思路）。
  ///
  /// 缓存目录是进程级、写死系统临时目录的：几个测试文件并发跑时，一个用例的
  /// `clear()` 会把另一个用例刚下的封面删掉，报出来的错（「不该再回源」）和
  /// 真正的原因毫无关系。每个文件指一个自己的子目录，各清各的。
  @visibleForTesting
  static void useDirectory(Directory? dir) => _dirOverride = dir;

  /// 一个封面文件的本地路径。
  static File _fileFor(String url) =>
      File('${_dir.path}/${md5.convert(utf8.encode(url))}.img');

  /// 当前封面缓存占用：多少张、多少字节。
  ///
  /// 口径与 [pathFor] 一致（一个 url 一张 `.img`；`.part` 是没下完的半截，
  /// 不计入）。只读统计默认吞掉扫描错误，避免把设置页带崩；清理后的核验
  /// 要传 [strict]，免得把扫描失败误报成「已经清空」。
  static Future<CacheUsage> usage({bool strict = false}) async {
    var bytes = 0;
    var count = 0;
    try {
      final dir = _dir;
      if (!await dir.exists()) return CacheUsage.empty;
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.img')) continue;
        bytes += await entity.length();
        count += 1;
      }
    } catch (_) {
      if (strict) rethrow;
      return CacheUsage.empty;
    }
    return CacheUsage(bytes, count);
  }

  /// 清空封面缓存：删掉目录里所有文件，**不抛**（清不掉就留着）。
  ///
  /// 内存里的命中/失败表一起清掉：留着旧路径只会让下一次 `pathFor` 先命中
  /// 一个已经不存在的文件，白跑一次 exists。
  static Future<void> clear() async {
    try {
      final dir = _dir;
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          if (entity is! File) continue;
          try {
            await entity.delete();
          } catch (_) {
            // 单个文件删不掉（被占用）不影响其它文件，下一次清空再收。
          }
        }
      }
    } catch (_) {
      // 目录读不到/删不掉只是占点空间，不该冒到设置页。
    }
    _hits.clear();
    _misses.clear();
    _verifiedAt.clear();
  }

  /// 同步窥视「这个 url 是否已经有本地文件」。
  ///
  /// 只读内存表，不碰磁盘、不发起下载：给 `CoverArt` 在 build 里判断能不能
  /// 先用本地图零延迟铺底。命中表只在 [pathFor] / [_fetch] 真正确认过文件后
  /// 才写入，所以这里返回的路径基本可信；文件后来被清掉的情况由调用方的
  /// `errorBuilder` 兜住。
  static String? peekCachedPath(String url) =>
      url.isEmpty ? null : _hits[url];

  /// Local playback should never wait for a missing notification cover.
  static Future<String?> cachedPathFor(String url) async {
    if (url.isEmpty) return null;
    // 已经确认过的封面直接返回，热路径（每次起播拼通知大图）不碰磁盘。
    final hit = _hits[url];
    if (hit != null) return hit;
    try {
      final file = _fileFor(url);
      if (await file.exists() && await file.length() > 1024) {
        _hits[url] = file.path;
        _verifiedAt[url] = DateTime.now();
        return file.path;
      }
      return null;
    } on FileSystemException {
      return null;
    }
  }

  /// 返回封面在本地的绝对路径；拿不到就返回 null，调用方自行回落网络地址。
  ///
  /// 超过 [budget] 不再等待 —— 宁可这一轮没有大图，也不能拖慢起播。
  static Future<String?> pathFor(
    String url, {
    Duration budget = const Duration(seconds: 3),
  }) async {
    if (url.isEmpty) return null;

    final hit = _hits[url];
    if (hit != null) {
      final verifiedAt = _verifiedAt[url];
      if (verifiedAt != null &&
          DateTime.now().difference(verifiedAt) < _hitVerifyTtl) {
        return hit;
      }
      if (await File(hit).exists()) {
        _verifiedAt[url] = DateTime.now();
        return hit;
      }
      _hits.remove(url);
      _verifiedAt.remove(url);
    }

    final missedAt = _misses[url];
    if (missedAt != null &&
        DateTime.now().difference(missedAt) < _missCooldown) {
      return null;
    }

    try {
      final path = await _fetchDedup(url).timeout(budget);
      if (path != null) {
        _hits[url] = path;
        _verifiedAt[url] = DateTime.now();
        _misses.remove(url);
      } else {
        _misses[url] = DateTime.now();
      }
      return path;
    } catch (_) {
      _misses[url] = DateTime.now();
      return null;
    }
  }

  /// 共享 HTTP 客户端：封面缓存一生都在下同一个图床的图，靠 keep-alive
  /// 复用连接，省掉每次请求重来的 DNS/TLS 握手。支持切网/回前台时主动换池。
  static HttpClient? _client;

  static HttpClient _httpClient() => _client ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 2)
    ..idleTimeout = const Duration(seconds: 20)
    ..maxConnectionsPerHost = 6;

  /// 网络切换或回前台时丢弃旧连接池，避免复用半开 socket。
  static void resetHttpClient() {
    final old = _client;
    _client = null;
    if (old == null) return;
    try {
      old.close(force: true);
    } catch (_) {}
  }

  /// 同一张封面可能被两处同时要（播放器起播拼通知大图、取色/色浆又各来一遍）：
  /// 去重到同一个 Future，避免两个 sink 往同一个 .part 里写、把文件写坏。
  static final Map<String, Future<String?>> _inflight = {};

  static Future<String?> _fetchDedup(String url) {
    final running = _inflight[url];
    if (running != null) return running;
    final fut = _fetch(url);
    _inflight[url] = fut;
    // 结果与异常都由真正 await 它的 pathFor 处理；这里只负责清理登记表，
    // 顺手吞掉镜像出来的那次 error，避免未处理的异步异常。
    fut
        .whenComplete(() => _inflight.remove(url))
        .catchError((Object _) => null);
    return fut;
  }

  static Future<String?> _fetch(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    if (!uri.isScheme('http') && !uri.isScheme('https')) return null;

    final file = _fileFor(url);
    final dir = file.parent;
    if (!await dir.exists()) await dir.create(recursive: true);
    // 上次播过这本书就直接复用，不再走网络。
    if (await file.exists() && await file.length() > 1024) {
      // 让 [peekCachedPath] 立刻就能看到：封面渲染器靠它零延迟铺底。
      _hits[url] = file.path;
      _verifiedAt[url] = DateTime.now();
      return file.path;
    }

    final tmp = File('${file.path}.part');
    HttpClientRequest? request;
    IOSink? sink;
    try {
      request = await _httpClient()
          .getUrl(uri)
          .timeout(const Duration(seconds: 6));
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final response = await request
          .close()
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != HttpStatus.ok) {
        try {
          await response.drain<void>().timeout(const Duration(seconds: 2));
        } catch (_) {}
        return null;
      }

      final opened = tmp.openWrite();
      sink = opened;
      var bytes = 0;
      await for (final chunk in response.timeout(const Duration(seconds: 6))) {
        bytes += chunk.length;
        // 8MB 封顶：封面不该这么大，超了当病态数据丢弃。
        if (bytes > 8 << 20) {
          await opened.close();
          sink = null;
          if (await tmp.exists()) await tmp.delete();
          return null;
        }
        opened.add(chunk);
      }
      await opened.close();
      sink = null;

      if (bytes <= 1024) {
        if (await tmp.exists()) await tmp.delete();
        return null;
      }
      await tmp.rename(file.path);
      return await _squareify(file);
    } catch (_) {
      try {
        request?.abort();
      } catch (_) {}
      try {
        await sink?.close();
      } catch (_) {}
      if (await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }
      return null;
    }
  }

  /// 通知大图槽位是正方形。
  ///
  /// 回声不少封面是 3:4 竖版（实测某本红色封面 361×448），原样塞进方槽会被
  /// 压窄，超级岛 / 锁屏里整块排版的文字列跟着左移，看起来比音乐 App 挤。
  /// 落盘前中心裁成 1:1 并缩到 [_side] 像素；解不出图（源站返回坏图、测试里
  /// 的假字节）就保留原文件 —— 美化封面绝不能变成丢封面。
  static Future<String> _squareify(File file) async {
    try {
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final w = image.width;
      final h = image.height;
      final side = math.min(w, h).toDouble();
      final ratio = w / h;
      final squareEnough = ratio >= 0.96 && ratio <= 1.04;
      if (w < 64 || h < 64 || (squareEnough && side <= _side)) {
        image.dispose();
        return file.path;
      }
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawImageRect(
        image,
        ui.Rect.fromLTWH((w - side) / 2, (h - side) / 2, side, side),
        ui.Rect.fromLTWH(0, 0, _side.toDouble(), _side.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
      image.dispose();
      final picture = recorder.endRecording();
      final out = await picture.toImage(_side, _side);
      picture.dispose();
      final data = await out.toByteData(format: ui.ImageByteFormat.png);
      out.dispose();
      if (data == null) return file.path;
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      return file.path;
    } catch (_) {
      return file.path;
    }
  }

  /// 大图边长上限：够 4x 屏上的通知图槽，又不至于把几百 KB 的图塞给系统。
  static const int _side = 512;

  static const String _userAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 GTListen';
}
