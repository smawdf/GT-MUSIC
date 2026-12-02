/// IO 平台（Android 优先）液体音效后端实现。
///
/// Android 侧接入 `MainActivity.kt` 注册的 `com.yg.gt_listen/liquid_sfx` 通道，
/// 底层使用 `AudioTrack(USAGE_ASSISTANCE_SONIFICATION)` 播放纯 Dart 本地合成的
/// 16-bit PCM 波形，完全绕开 `PlayerService` 与系统媒体焦点，不打断音乐播放。
/// 任意通道异常 / `MissingPluginException` 均安全吞下并降级，保证主题切换始终成功。
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'liquid_reveal_path.dart';
import 'liquid_sound_backend.dart';
import 'liquid_sound_synth.dart';

const String kLiquidSfxChannelName = 'com.yg.gt_listen/liquid_sfx';

LiquidAudioBackend createPlatformLiquidAudioBackend() =>
    MethodChannelLiquidAudioBackend();

/// 通过平台通道驱动原生低延迟提示音播放的后端。
class MethodChannelLiquidAudioBackend implements LiquidAudioBackend {
  MethodChannelLiquidAudioBackend({
    MethodChannel? channel,
    bool? isSupportedPlatform,
  }) : _channel = channel ?? const MethodChannel(kLiquidSfxChannelName),
       _supported = isSupportedPlatform ?? Platform.isAndroid;

  final MethodChannel _channel;
  final bool _supported;

  bool _unlocked = false;
  bool _unavailable = false;
  bool _disposed = false;
  double _lastSentFlowGain = -1.0;

  @override
  Future<bool> unlock() async {
    if (_disposed || !_supported || _unavailable) return false;
    if (_unlocked) return true;
    try {
      final bool? ok = await _channel.invokeMethod<bool>('unlock', <String, Object>{
        'sampleRate': LiquidSoundSynth.sampleRate,
      });
      _unlocked = ok ?? true;
      return _unlocked;
    } on MissingPluginException {
      _unavailable = true;
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> playOneShot(
    LiquidSoundStage stage,
    LiquidRevealDirection direction,
    double volume,
  ) async {
    if (_disposed || !_supported || _unavailable) return;
    final double gain = volume.clamp(0.0, 1.0);
    if (gain <= 0.001) return;
    final Int16List pcm = LiquidSoundSynth.pcmFor(stage, direction);
    final Uint8List bytes = pcm.buffer.asUint8List(
      pcm.offsetInBytes,
      pcm.lengthInBytes,
    );
    try {
      await _channel.invokeMethod<void>('playOneShot', <String, Object>{
        'id': '${stage.name}_${direction.name}',
        'pcm': bytes,
        'sampleRate': LiquidSoundSynth.sampleRate,
        'volume': gain,
      });
    } on MissingPluginException {
      _unavailable = true;
    } catch (_) {
      // 音频播放异常不得阻断主题切换。
    }
  }

  @override
  Future<void> startFlow(
    LiquidRevealDirection direction,
    double volume,
  ) async {
    if (_disposed || !_supported || _unavailable) return;
    final double gain = volume.clamp(0.0, 1.0);
    if (gain <= 0.001) return;
    final Int16List pcm = LiquidSoundSynth.pcmFor(
      LiquidSoundStage.flow,
      direction,
    );
    final Uint8List bytes = pcm.buffer.asUint8List(
      pcm.offsetInBytes,
      pcm.lengthInBytes,
    );
    _lastSentFlowGain = gain;
    try {
      await _channel.invokeMethod<void>('startFlow', <String, Object>{
        'id': 'flow_${direction.name}',
        'pcm': bytes,
        'sampleRate': LiquidSoundSynth.sampleRate,
        'volume': gain,
      });
    } on MissingPluginException {
      _unavailable = true;
    } catch (_) {}
  }

  @override
  void updateFlow(double waveLevel, double volume) {
    if (_disposed || !_supported || _unavailable) return;
    // 随液位上升平滑微调流水响度：中段最自然，临近顶缘轻收，避免尾声突兀。
    final double levelCurve =
        (0.55 + 0.45 * (1.0 - (waveLevel - 0.55).abs() * 1.15)).clamp(0.18, 1.0);
    final double gain = (volume * levelCurve).clamp(0.0, 1.0);
    if ((gain - _lastSentFlowGain).abs() < 0.02) return;
    _lastSentFlowGain = gain;
    unawaited(_invokeQuietly('updateFlow', <String, Object>{'volume': gain}));
  }

  @override
  Future<void> stopFlow({bool fadeOut = true}) async {
    _lastSentFlowGain = -1.0;
    if (_disposed || !_supported || _unavailable) return;
    await _invokeQuietly('stopFlow', <String, Object>{'fadeOut': fadeOut});
  }

  @override
  Future<void> stopAll() async {
    _lastSentFlowGain = -1.0;
    if (_disposed || !_supported || _unavailable) return;
    await _invokeQuietly('stopAll', const <String, Object>{});
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _lastSentFlowGain = -1.0;
    if (!_supported || _unavailable) return;
    try {
      await _channel.invokeMethod<void>('dispose');
    } catch (_) {}
  }

  Future<void> _invokeQuietly(String method, Map<String, Object> args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      _unavailable = true;
    } catch (_) {}
  }
}
