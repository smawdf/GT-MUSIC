/// 液体切换音效底层播放后端契约与跨平台默认工厂。
///
/// - Android：通过独立 `MethodChannel('com.yg.gt_listen/liquid_sfx')` 驱动原生
///   `AudioTrack`（`USAGE_ASSISTANCE_SONIFICATION`），不抢占主播放器焦点、不改写
///   媒体通知栏，也不影响正在播放的音乐；
/// - Web：通过 Web Audio API（`AudioContext`）在用户交互后懒初始化/恢复并本地合成；
/// - 其他平台 / 测试 / 音频不可用：安全静默降级，绝不抛未捕获异常阻塞主题切换。
library;

import 'liquid_reveal_path.dart';
import 'liquid_sound_backend_io.dart'
    if (dart.library.js_interop) 'liquid_sound_backend_web.dart' as platform;
import 'liquid_sound_synth.dart';

/// 可插拔的底层音频播放后端。
abstract class LiquidAudioBackend {
  /// 仅在用户交互后调用：初始化或恢复音频上下文/通道。返回是否成功解锁。
  Future<bool> unlock();

  /// 播放单次短促音效（`pour` / `splash` / `settle` / `reducedTick`）。
  Future<void> playOneShot(
    LiquidSoundStage stage,
    LiquidRevealDirection direction,
    double volume,
  );

  /// 启动低音量连续流水声（`flow`）。
  Future<void> startFlow(
    LiquidRevealDirection direction,
    double volume,
  );

  /// 随动画真实液位进度平滑更新流水音量与质感。
  void updateFlow(double waveLevel, double volume);

  /// 停止连续流水声（正常完成可短淡出；中断/静音/后台/卸载立即停止）。
  Future<void> stopFlow({bool fadeOut = true});

  /// 停止当前所有活跃音源（用于重复点击防叠加、静音、切后台、销毁）。
  Future<void> stopAll();

  /// 释放底层音源连接。
  Future<void> dispose();
}

/// 无声兜底后端（用于单元测试或音频不可用环境）。
class NoopLiquidAudioBackend implements LiquidAudioBackend {
  const NoopLiquidAudioBackend();

  @override
  Future<bool> unlock() async => false;

  @override
  Future<void> playOneShot(
    LiquidSoundStage stage,
    LiquidRevealDirection direction,
    double volume,
  ) async {}

  @override
  Future<void> startFlow(
    LiquidRevealDirection direction,
    double volume,
  ) async {}

  @override
  void updateFlow(double waveLevel, double volume) {}

  @override
  Future<void> stopFlow({bool fadeOut = true}) async {}

  @override
  Future<void> stopAll() async {}

  @override
  Future<void> dispose() async {}
}

/// 创建当前平台默认音频后端。
LiquidAudioBackend createDefaultLiquidAudioBackend() =>
    platform.createPlatformLiquidAudioBackend();
