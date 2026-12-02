/// Web 平台液体音效后端：基于标准 Web Audio API (`AudioContext`) 本地合成与播放。
///
/// 仅依赖 Dart SDK 内置 `dart:js_interop`（零额外第三方依赖）：
/// - 仅在用户交互调用 [unlock] 时创建/恢复 `AudioContext`，绝不自动播放；
/// - 复用 [LiquidSoundSynth] 合成的纯净水声 PCM 波形，并通过 Web Audio `GainNode`
///   与 `BiquadFilterNode` 随动画实际液位进度做平滑包络控制；
/// - 中断、静音、切后台或销毁时立刻停止并断开全部音源节点连接。
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'liquid_reveal_path.dart';
import 'liquid_sound_backend.dart';
import 'liquid_sound_synth.dart';

LiquidAudioBackend createPlatformLiquidAudioBackend() =>
    WebAudioLiquidBackend();

@JS('AudioContext')
extension type _JsAudioContext._(JSObject _) implements JSObject {
  external factory _JsAudioContext();

  external String get state;
  external double get currentTime;
  external _JsAudioNode get destination;

  external JSPromise<JSAny?> resume();
  external JSPromise<JSAny?> close();
  external _JsAudioBuffer createBuffer(
    int numberOfChannels,
    int length,
    int sampleRate,
  );
  external _JsBufferSourceNode createBufferSource();
  external _JsGainNode createGain();
  external _JsBiquadFilterNode createBiquadFilter();
}

extension type _JsAudioNode._(JSObject _) implements JSObject {
  external void connect(_JsAudioNode destination);
  external void disconnect();
}

extension type _JsAudioParam._(JSObject _) implements JSObject {
  external double get value;
  external void setValueAtTime(double value, double startTime);
  external void linearRampToValueAtTime(double value, double endTime);
  external void setTargetAtTime(
    double target,
    double startTime,
    double timeConstant,
  );
  external void cancelScheduledValues(double cancelTime);
}

extension type _JsAudioBuffer._(JSObject _) implements JSObject {
  external void copyToChannel(JSFloat32Array source, int channelNumber);
}

extension type _JsBufferSourceNode._(JSObject _) implements _JsAudioNode {
  external set buffer(_JsAudioBuffer? value);
  external set loop(bool value);
  external set onended(JSFunction? handler);
  external void start([double when]);
  external void stop([double when]);
}

extension type _JsGainNode._(JSObject _) implements _JsAudioNode {
  external _JsAudioParam get gain;
}

extension type _JsBiquadFilterNode._(JSObject _) implements _JsAudioNode {
  external set type(String value);
  external _JsAudioParam get frequency;
}

class WebAudioLiquidBackend implements LiquidAudioBackend {
  _JsAudioContext? _ctx;
  final Set<_JsBufferSourceNode> _activeOneShots = <_JsBufferSourceNode>{};
  _JsBufferSourceNode? _flowSource;
  _JsGainNode? _flowGain;
  _JsBiquadFilterNode? _flowFilter;
  bool _disposed = false;

  @override
  Future<bool> unlock() async {
    if (_disposed) return false;
    try {
      _ctx ??= _JsAudioContext();
      if (_ctx!.state == 'suspended') {
        await _ctx!.resume().toDart;
      }
      return _ctx!.state == 'running';
    } catch (_) {
      return false;
    }
  }

  _JsAudioBuffer _bufferFromPcm(_JsAudioContext ctx, Int16List pcm) {
    final _JsAudioBuffer buf = ctx.createBuffer(
      1,
      pcm.length,
      LiquidSoundSynth.sampleRate,
    );
    final Float32List channel = Float32List(pcm.length);
    for (int i = 0; i < pcm.length; i++) {
      channel[i] = pcm[i] / 32768.0;
    }
    buf.copyToChannel(channel.toJS, 0);
    return buf;
  }

  @override
  Future<void> playOneShot(
    LiquidSoundStage stage,
    LiquidRevealDirection direction,
    double volume,
  ) async {
    if (_disposed) return;
    final double gainVal = volume.clamp(0.0, 1.0);
    if (gainVal <= 0.001) return;
    try {
      final bool ok = await unlock();
      final _JsAudioContext? ctx = _ctx;
      if (!ok || ctx == null || _disposed) return;

      final Int16List pcm = LiquidSoundSynth.pcmFor(stage, direction);
      final _JsAudioBuffer buf = _bufferFromPcm(ctx, pcm);
      final _JsBufferSourceNode src = ctx.createBufferSource();
      final _JsGainNode gain = ctx.createGain();
      src.buffer = buf;
      gain.gain.setValueAtTime(gainVal, ctx.currentTime);
      src.connect(gain);
      gain.connect(ctx.destination);

      _activeOneShots.add(src);
      src.onended = ((JSAny? _) {
        _activeOneShots.remove(src);
        try {
          src.disconnect();
          gain.disconnect();
        } catch (_) {}
      }).toJS;
      src.start();
    } catch (_) {}
  }

  @override
  Future<void> startFlow(
    LiquidRevealDirection direction,
    double volume,
  ) async {
    if (_disposed) return;
    await stopFlow(fadeOut: false);
    final double gainVal = volume.clamp(0.0, 1.0);
    if (gainVal <= 0.001) return;
    try {
      final bool ok = await unlock();
      final _JsAudioContext? ctx = _ctx;
      if (!ok || ctx == null || _disposed) return;

      final Int16List pcm = LiquidSoundSynth.pcmFor(
        LiquidSoundStage.flow,
        direction,
      );
      final _JsAudioBuffer buf = _bufferFromPcm(ctx, pcm);
      final _JsBufferSourceNode src = ctx.createBufferSource();
      final _JsBiquadFilterNode filter = ctx.createBiquadFilter();
      final _JsGainNode gain = ctx.createGain();
      src.buffer = buf;
      src.loop = true;

      filter.type = 'lowpass';
      filter.frequency.setValueAtTime(
        direction == LiquidRevealDirection.toLight ? 2400.0 : 1200.0,
        ctx.currentTime,
      );
      gain.gain.setValueAtTime(0.0001, ctx.currentTime);
      gain.gain.linearRampToValueAtTime(gainVal, ctx.currentTime + 0.045);

      src.connect(filter);
      filter.connect(gain);
      gain.connect(ctx.destination);
      src.start();

      _flowSource = src;
      _flowFilter = filter;
      _flowGain = gain;
    } catch (_) {}
  }

  @override
  void updateFlow(double waveLevel, double volume) {
    final _JsAudioContext? ctx = _ctx;
    final _JsGainNode? gain = _flowGain;
    if (_disposed || ctx == null || gain == null) return;
    try {
      final double levelCurve =
          (0.55 + 0.45 * (1.0 - (waveLevel - 0.55).abs() * 1.15))
              .clamp(0.18, 1.0);
      final double target = (volume * levelCurve).clamp(0.0001, 1.0);
      gain.gain.setTargetAtTime(target, ctx.currentTime, 0.03);
    } catch (_) {}
  }

  @override
  Future<void> stopFlow({bool fadeOut = true}) async {
    final _JsBufferSourceNode? src = _flowSource;
    final _JsGainNode? gain = _flowGain;
    final _JsBiquadFilterNode? filter = _flowFilter;
    final _JsAudioContext? ctx = _ctx;
    _flowSource = null;
    _flowGain = null;
    _flowFilter = null;
    if (src == null) return;

    try {
      if (fadeOut && ctx != null && gain != null && ctx.state == 'running') {
        final double now = ctx.currentTime;
        gain.gain.cancelScheduledValues(now);
        gain.gain.setValueAtTime(gain.gain.value, now);
        gain.gain.linearRampToValueAtTime(0.0001, now + 0.045);
        src.stop(now + 0.055);
      } else {
        src.stop();
      }
    } catch (_) {}
    try {
      src.disconnect();
      filter?.disconnect();
      gain?.disconnect();
    } catch (_) {}
  }

  @override
  Future<void> stopAll() async {
    await stopFlow(fadeOut: false);
    final List<_JsBufferSourceNode> list =
        List<_JsBufferSourceNode>.of(_activeOneShots);
    _activeOneShots.clear();
    for (final _JsBufferSourceNode src in list) {
      try {
        src.stop();
        src.disconnect();
      } catch (_) {}
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stopAll();
    final _JsAudioContext? ctx = _ctx;
    _ctx = null;
    if (ctx != null) {
      try {
        await ctx.close().toDart;
      } catch (_) {}
    }
  }
}
