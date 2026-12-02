/// 网络类型探测与「移动网络省流」档位封顶。
///
/// 探测本身是一层极薄的 MethodChannel：只有 Android 真机才有实现，其它平台
/// （含 flutter_tester / web）根本不注册那个通道 —— 所以 [_supported] 守卫是
/// 硬约束：非 Android 直接回 wifi，绝不碰未注册的 channel（否则测试里会卡死）。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'music_quality.dart';

/// 当前承载流量的网络类型。
enum NetworkTransport { wifi, cellular, other }

/// 网络类型后端的抽象，测试可以注入假的。
abstract interface class NetworkTypeBackend {
  Future<NetworkTransport> current();
}

/// 走原生（`MainActivity.kt`）的 [NetworkTypeBackend]。
final class PlatformNetworkTypeBackend implements NetworkTypeBackend {
  const PlatformNetworkTypeBackend({this.channel = const MethodChannel(_channelName)});

  static const String _channelName = 'com.yg.gt_listen/network';

  final MethodChannel channel;

  /// 只有 Android 真机才允许调用 MethodChannel。
  ///
  /// `flutter_tester` 的 `Platform.isAndroid` 为 false（在 Windows 上跑测试时
  /// 是 Windows），通道没注册；一旦调用就会抛 MissingPluginException 或卡死。
  /// 非 Android / Web 一律当作 Wi-Fi —— 这些平台本来也不需要省流。
  static bool get _supported => !kIsWeb && Platform.isAndroid;

  @override
  Future<NetworkTransport> current() async {
    if (!_supported) return NetworkTransport.wifi;
    try {
      final raw = await channel.invokeMethod<String>('transport');
      return switch (raw) {
        'wifi' => NetworkTransport.wifi,
        'cellular' => NetworkTransport.cellular,
        _ => NetworkTransport.other,
      };
    } catch (_) {
      // 原生侧任何异常（未注册 / 权限被 ROM 拒绝 / 无活跃网络）都当成 Wi-Fi：
      // 宁可多放一档音质，也不要让解析链路因为探测失败而整首歌不播。
      return NetworkTransport.wifi;
    }
  }
}

/// 按网络类型解析实际使用的音质档。
///
/// 只有「开了省流 + 正在走移动网络」这一条路才封顶；其余情况原样返回
/// [preferred]。封顶取 [preferred] 与 [cellularLimit] 中**较低**的一档
/// （按 [MusicQuality.rank]：k128 最低、master 最高），并且绝不反向抬升 ——
/// 用户选了 128k 时即使上限是 320k 也仍按 128k 走。
MusicQuality resolveQualityForNetwork({
  required MusicQuality preferred,
  required bool cellularSaver,
  required MusicQuality cellularLimit,
  required NetworkTransport transport,
}) {
  if (!cellularSaver || transport != NetworkTransport.cellular) return preferred;
  return preferred.rank <= cellularLimit.rank ? preferred : cellularLimit;
}
