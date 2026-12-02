import 'package:flutter/services.dart';

/// 系统通知栏里的下载进度（应用外也能看到）。
///
/// 原生侧在 [MainActivity] 的 `com.yg.gt_listen/downloads` 通道里建通知：
/// 整本显示集数百分比，单集显示字节百分比；失败/无插件时静默忽略。
class DownloadNotify {
  static const MethodChannel _channel = MethodChannel(
    'com.yg.gt_listen/downloads',
  );

  static Future<void> progress({
    required String text,
    required int percent,
    required bool indeterminate,
  }) async {
    try {
      await _channel.invokeMethod<void>('progress', <String, Object>{
        'text': text,
        'percent': percent,
        'indeterminate': indeterminate,
      });
    } catch (_) {
      // 桌面 / 单测没有原生插件：通知失败不该影响下载。
    }
  }

  static Future<void> done(String text) async {
    try {
      await _channel.invokeMethod<void>('done', <String, Object>{'text': text});
    } catch (_) {}
  }

  static Future<void> clear() async {
    try {
      await _channel.invokeMethod<void>('clear');
    } catch (_) {}
  }
}
