/// 统一系统分享与海报存图桥接。
///
/// 走 `MainActivity.kt` 已注册的 `com.yg.gt_listen/share` MethodChannel：
/// - `shareImage`：PNG 写入 MediaStore / FileProvider 并调系统分享面板（发图）；
/// - `saveImage`：PNG 直接存入系统相册 `Pictures/GTListen`；
/// - `shareText`：拉起系统分享面板发送纯文本（微信/QQ/备忘录等）。
///
/// 桌面/单测环境下自动捕获 [MissingPluginException] 返回 `false`，由上层
/// 走临时目录或剪贴板兜底，绝不抛异常。
library;

import 'dart:convert' show base64Url, jsonDecode, utf8;
import 'dart:io' show Directory, File;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart'
    show
        Clipboard,
        ClipboardData,
        MethodChannel,
        MissingPluginException,
        PlatformException;
import 'package:flutter/widgets.dart' show GlobalKey;

import '../music_platform.dart';

typedef ShareImageHandler =
    Future<bool> Function(Uint8List pngBytes, String title, String text);
typedef SaveImageHandler = Future<bool> Function(Uint8List pngBytes);
typedef ShareTextHandler = Future<bool> Function(String title, String text);

/// 一个待分享给系统/其它应用的文件。
final class ShareFilePayload {
  const ShareFilePayload({
    required this.name,
    required this.bytes,
    this.mimeType = 'application/octet-stream',
  });

  final String name;
  final Uint8List bytes;
  final String mimeType;
}

abstract final class ShareBridge {
  static const MethodChannel _channel = MethodChannel('com.yg.gt_listen/share');

  @visibleForTesting
  static ShareImageHandler? testShareImage;

  @visibleForTesting
  static SaveImageHandler? testSaveImage;

  @visibleForTesting
  static ShareTextHandler? testShareText;

  @visibleForTesting
  static Future<Uint8List?> Function(GlobalKey boundaryKey)? testCapturePng;

  @visibleForTesting
  static Future<void> Function(ClipboardData data) clipboardWriter =
      Clipboard.setData;

  static Future<bool> shareImage(
    Uint8List pngBytes, {
    required String title,
    String text = '',
  }) async {
    final override = testShareImage;
    if (override != null) return override(pngBytes, title, text);
    if (pngBytes.isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('shareImage', <String, Object>{
        'bytes': pngBytes,
        'title': title,
        'text': text,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> saveImage(Uint8List pngBytes) async {
    final override = testSaveImage;
    if (override != null) return override(pngBytes);
    if (pngBytes.isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('saveImage', <String, Object>{
        'bytes': pngBytes,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> shareText({
    required String title,
    required String text,
  }) async {
    final override = testShareText;
    if (override != null) return override(title, text);
    if (text.trim().isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('shareText', <String, Object>{
        'title': title,
        'text': text,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 把多个文件一次性交给原生分享面板（音源合集 / 批量导出）。
  static Future<bool> shareFiles({
    required List<ShareFilePayload> files,
    String title = '分享音源',
    String text = '',
  }) async {
    if (files.isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'shareFiles',
        <String, Object>{
          'files': [
            for (final f in files)
              <String, Object>{
                'name': f.name,
                'bytes': f.bytes,
                'mime': f.mimeType,
              },
          ],
          'title': title,
          'text': text,
        },
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 将 [RepaintBoundary] 渲染为高清 PNG 字节。
  static Future<Uint8List?> captureBoundaryPng(
    GlobalKey boundaryKey, {
    double pixelRatio = 3.0,
  }) async {
    final override = testCapturePng;
    if (override != null) return override(boundaryKey);
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final data = await image.toByteData(format: ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  /// 写临时 PNG 文件作为桌面/低版本相册不可用时的兜底。
  static Future<File?> writeTempPng(
    Uint8List pngBytes, {
    String prefix = 'gt_music_share',
  }) async {
    if (pngBytes.isEmpty) return null;
    try {
      final file = File(
        '${Directory.systemTemp.path}/${prefix}_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(pngBytes, flush: true);
      return file;
    } catch (_) {
      return null;
    }
  }

  /// 根据 rid 推导可打开的平台原页链接（推不出时返回 null）。
  static String? platformWebUrl(String rid) {
    final r = rid.trim();
    if (r.startsWith('wy:')) {
      final id = r.substring(3).trim();
      if (RegExp(r'^\d+$').hasMatch(id) && id != '0') {
        return 'https://music.163.com/#/song?id=$id';
      }
    }
    if (r.startsWith('qq:')) {
      final payload = r.substring(3).trim();
      final mid = _extractQqMid(payload);
      if (mid != null && mid.isNotEmpty) {
        return 'https://y.qq.com/n/ryqq/songDetail/$mid';
      }
    }
    if (r.startsWith('kw:')) {
      final id = r.substring(3).trim();
      if (RegExp(r'^\d+$').hasMatch(id)) {
        return 'https://www.kuwo.cn/play_detail/$id';
      }
    }
    if (r.startsWith('bili:')) {
      final parts = r.split(':');
      if (parts.length >= 2 && parts[1].startsWith('BV')) {
        return 'https://www.bilibili.com/video/${parts[1]}';
      }
    }
    return null;
  }

  static String? _extractQqMid(String payload) {
    if (payload.isEmpty) return null;
    try {
      final normalized = base64Url.normalize(payload);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final obj = jsonDecode(decoded);
      if (obj is Map) {
        final m = obj['m'] ?? obj['mid'] ?? obj['songmid'];
        if (m is String && m.trim().isNotEmpty) return m.trim();
      }
    } catch (_) {
      // 非 base64 编码时若本身像 QQ songmid（字母数字），直接使用。
      if (RegExp(r'^[0-9A-Za-z]{8,24}$').hasMatch(payload)) return payload;
    }
    return null;
  }

  /// 生成一首歌的标准分享文本（含歌名、歌手、平台、可选音质与原页链接）。
  static String buildSongShareText({
    required String title,
    String artist = '',
    String rid = '',
    String qualityLabel = '',
    String platformLabel = '',
  }) {
    final cleanTitle = title.trim().isEmpty ? '未知歌曲' : title.trim();
    final cleanArtist = artist.trim();
    final platform = platformLabel.trim().isNotEmpty
        ? platformLabel.trim()
        : (MusicPlatform.fromRid(rid)?.label ??
            (rid.startsWith('bili:') ? '哔哩哔哩' : ''));
    final head = cleanArtist.isEmpty ? '《$cleanTitle》' : '《$cleanTitle》- $cleanArtist';
    final meta = <String>[
      if (platform.isNotEmpty) platform,
      if (qualityLabel.trim().isNotEmpty) qualityLabel.trim(),
    ].join(' · ');
    final url = platformWebUrl(rid);
    final buf = StringBuffer('分享一首好歌：$head');
    if (meta.isNotEmpty) buf.write('（$meta）');
    if (url != null) buf.write('\n$url');
    buf.write('\n—— 来自 GT Music');
    return buf.toString();
  }
}
