/// 外部应用把音源文件分享给 GT Music 时走的 MethodChannel。
///
/// 原生侧在收到 ACTION_SEND 的多文件/单文件后，可以直接调用 Dart 的
/// `onFiles`，也可以把文件攒在原生队列里，等 Dart 侧就绪后 `consumePending`
/// 一次性取回。两边都用 [parseFiles] 的约定：name(String) + bytes(Uint8List)。
library;

import 'dart:typed_data';

import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, MissingPluginException, PlatformException;

import '../lx_script_file.dart';

final class IncomingImportBridge {
  const IncomingImportBridge._();

  static const MethodChannel _channel =
      MethodChannel('com.yg.gt_listen/incoming_import');

  /// 注册原生主动推送文件的回调；传 null 取消监听。
  static void setHandler(void Function(List<LxScannedFile> files)? onFiles) {
    if (onFiles == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'onFiles') {
        onFiles(parseFiles(call.arguments));
      }
      return null;
    });
  }

  /// 取出原生侧暂存、尚未交付的文件（通常冷启动时调用一次）。
  static Future<List<LxScannedFile>> consumePending() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('consumePending');
      return parseFiles(raw);
    } on MissingPluginException {
      return const <LxScannedFile>[];
    } on PlatformException {
      return const <LxScannedFile>[];
    } catch (_) {
      return const <LxScannedFile>[];
    }
  }

  /// 把原生传来的原始列表转成导入层认识的 [LxScannedFile]；坏条目直接跳过。
  static List<LxScannedFile> parseFiles(Object? raw) {
    if (raw is! List) return const <LxScannedFile>[];
    final out = <LxScannedFile>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final name = entry['name'];
      final bytes = entry['bytes'];
      if (name is! String || name.isEmpty) continue;
      final List<int> data;
      if (bytes is Uint8List) {
        data = bytes;
      } else if (bytes is List<int>) {
        data = bytes;
      } else {
        continue;
      }
      out.add(LxScannedFile(name, data));
    }
    return List<LxScannedFile>.unmodifiable(out);
  }
}
