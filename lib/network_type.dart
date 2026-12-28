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

/// Android 后台/网络诊断快照（由 `MainActivity.backgroundStatus` 提供）。
/// 仅用于失败时打点，不参与播放决策。
final class BackgroundNetworkDiag {
  const BackgroundNetworkDiag({
    required this.transport,
    required this.hasInternet,
    required this.validated,
    required this.batteryOptimizationIgnored,
    required this.powerSaveMode,
    required this.restrictBackgroundStatus,
  });

  final String transport;
  final bool hasInternet;
  final bool validated;
  final bool batteryOptimizationIgnored;
  final bool powerSaveMode;
  final String restrictBackgroundStatus;

  /// 一句话摘要：正常时只给网络类型，异常时把可疑开关并列出来。
  String toShortLog() {
    final base = switch (transport) {
      'wifi' => 'wifi',
      'cellular' => '蜂窝',
      _ => '无网络',
    };
    final flags = <String>[
      if (!hasInternet) '无互联网能力',
      if (!validated) '未验证',
      if (!batteryOptimizationIgnored) '电池优化未豁免',
      if (powerSaveMode) '省电模式',
      if (restrictBackgroundStatus == 'enabled') '后台流量受限',
    ];
    return flags.isEmpty ? base : '$base/${flags.join('·')}';
  }
}

/// 读取 Android 后台/网络诊断。非 Android、通道缺失或解析失败一律返回 null。
Future<BackgroundNetworkDiag?> readBackgroundNetworkDiag() async {
  if (kIsWeb || !Platform.isAndroid) return null;
  try {
    final raw = await const MethodChannel('com.yg.gt_listen/network')
        .invokeMapMethod<String, Object>('backgroundStatus');
    if (raw == null) return null;
    return BackgroundNetworkDiag(
      transport: raw['transport']?.toString() ?? 'other',
      hasInternet: raw['hasInternet'] == true,
      validated: raw['validated'] == true,
      batteryOptimizationIgnored: raw['batteryOptimizationIgnored'] != false,
      powerSaveMode: raw['powerSaveMode'] == true,
      restrictBackgroundStatus:
          raw['restrictBackgroundStatus']?.toString() ?? 'disabled',
    );
  } catch (_) {
    // 诊断只读：收不到就完全沉默，绝不把加载失败变成通道异常。
    return null;
  }
}

/// 请求忽略电池优化（Android 6+）。非 Android / 失败一律返回 false。
Future<bool> requestIgnoreBatteryOptimizations() async {
  if (kIsWeb || !Platform.isAndroid) return false;
  try {
    return await const MethodChannel('com.yg.gt_listen/network')
            .invokeMethod<bool>('requestIgnoreBatteryOptimizations') ==
        true;
  } catch (_) {
    return false;
  }
}

/// 测试钩子：替换后台解析锁的 acquire/release，避免依赖平台通道。
@visibleForTesting
Future<void> Function(Duration timeout)? acquireResolveLockOverride;

/// 测试钩子：见 [acquireResolveLockOverride]。
@visibleForTesting
Future<void> Function()? releaseResolveLockOverride;

const _resolveLockChannel = MethodChannel('com.yg.gt_listen/network');

/// 进程内共享的原生保活锁引用计数（播放器解析与后台下载可并发持有，
/// 避免一方释放把另一方正在使用的 WakeLock/WifiLock 提前撤掉）。
int _nativeResolveLockRefs = 0;

/// 后台解析直链 / 后台下载期间申请 CPU + Wi-Fi 保活锁（原生侧带硬性超时上限）。
///
/// 非 Android / Web / 通道缺失一律静默 no-op：保活失败绝不该变成通道异常。
Future<void> acquireBackgroundResolveLock({
  Duration timeout = const Duration(seconds: 90),
}) async {
  final override = acquireResolveLockOverride;
  if (override != null) return override(timeout);
  if (kIsWeb || !Platform.isAndroid) return;
  _nativeResolveLockRefs++;
  try {
    // 每次进入都刷新原生硬超时窗口，避免长队列后台下载超过 90s 后锁被自动回收。
    await _resolveLockChannel.invokeMethod<bool>(
      'acquireResolveLock',
      <String, Object>{'timeoutMs': timeout.inMilliseconds},
    );
  } catch (_) {
    // 原生侧不可用：解析/下载照常跑，不把保活失败当成业务失败。
  }
}

/// 释放后台解析保活锁；重复调用安全。
Future<void> releaseBackgroundResolveLock() async {
  final override = releaseResolveLockOverride;
  if (override != null) return override();
  if (kIsWeb || !Platform.isAndroid) return;
  if (_nativeResolveLockRefs > 0) _nativeResolveLockRefs--;
  if (_nativeResolveLockRefs > 0) return;
  try {
    await _resolveLockChannel.invokeMethod<bool>('releaseResolveLock');
  } catch (_) {
    // 同上：失败完全沉默。
  }
}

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
