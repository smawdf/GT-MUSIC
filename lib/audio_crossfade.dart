import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

/// 一条可注入的音频轨。
///
/// 真机实现是 [JustAudioCrossfadeDeck]（一个独立的 just_audio AudioPlayer）；
/// 单测里塞一个假 deck 就能 verifies 混音曲线与生命周期，不碰 platform channel。
abstract class CrossfadeDeck {
  Future<void> prepare(String url, [Map<String, String>? headers]);
  Future<void> setVolume(double v);
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> dispose();

  Duration get position;
  Duration? get duration;
  bool get playing;
}

/// 交给副轨的待播源。headers 用于 B 站那类绑定 UA/Referer 的直链。
@immutable
class CrossfadeSource {
  const CrossfadeSource(this.url, {this.headers = const <String, String>{}});

  final String url;
  final Map<String, String> headers;
}

/// 包装一条独立 AudioPlayer 的真实 deck。
class JustAudioCrossfadeDeck implements CrossfadeDeck {
  JustAudioCrossfadeDeck()
      : _player = AudioPlayer(
          handleInterruptions: false,
          handleAudioSessionActivation: false,
        );

  final AudioPlayer _player;

  /// 真实底层播放器（仅 PlayerService 在同源衔接时需要）。
  AudioPlayer get player => _player;

  @override
  Future<void> prepare(String url, [Map<String, String>? headers]) async {
    await _player.setUrl(
      url,
      headers: headers,
      preload: true,
    );
    await _player.setVolume(0.0);
  }

  @override
  Future<void> setVolume(double v) => _player.setVolume(v.clamp(0.0, 1.0));

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() async {
    await _player.pause();
    await _player.stop();
  }

  @override
  Future<void> dispose() => _player.dispose();

  @override
  Duration get position => _player.position;

  @override
  Duration? get duration => _player.duration;

  @override
  bool get playing => _player.playing;
}

/// 等功率交叉淡化曲线。
///
/// t ∈ [0,1]：out = cos(t·π/2)，in = sin(t·π/2)。
/// 两者平方和恒为 1 —— 中点两条轨各 -3dB，叠加后响度不塌陷
/// （线性 fade 在中点会掉到 0.5 ≈ -6dB）。
abstract final class EqualPowerCrossfade {
  static double _t(double t) => t.isNaN ? 0.0 : t.clamp(0.0, 1.0);

  static double outgoingGain(double t) =>
      math.cos(_t(t) * math.pi / 2.0);

  static double incomingGain(double t) =>
      math.sin(_t(t) * math.pi / 2.0);
}

/// 管理「待命副轨」的预装载、双轨重叠混音与无缝衔接。
///
/// 生命周期铁律：任何一次 prepare/start/promote 都带代号；用户 pause / seek /
/// 切歌 / dispose 时 [cancel] 会当场作废旧代号、停掉副轨、清掉预装载标记。
/// 这样绝不会出现「主轨暂停了，副轨还在那儿一直唱」的幽灵声。
class CrossfadeController {
  CrossfadeController({ required this.deckFactory });

  /// 每次需要副轨时新建一条轨；真机传 () => JustAudioCrossfadeDeck()。
  final CrossfadeDeck Function() deckFactory;

  static const Duration step = Duration(milliseconds: 50);
  static const int maxSeconds = 12;

  CrossfadeDeck? _deck;
  /// 当前 deck 归哪一代 prepare 所有。更新代号时必须同时转移它，
  /// 否则旧 prepare 的收尾会误停掉新一代已经准备好的副轨。
  int _deckGen = 0;
  String? _preparedKey;
  int _operationGen = 0;
  bool _preparing = false;
  bool _crossfading = false;
  bool _disposed = false;
  Timer? _timer;
  VoidCallback? _activeCancel;

  bool get isDisposed => _disposed;
  bool get isCrossfading => _crossfading;
  bool get isPrepared => _preparedKey != null && !_preparing;
  bool isPreparedFor(String key) => isPrepared && _preparedKey == key;
  String? get preparedKey => _preparedKey;

  /// 交接瞬间副轨的真实进度：重建主轨时用它对齐时间轴。
  Duration get preparedDeckPosition => _deck?.position ?? Duration.zero;

  /// 提前把下一首装载到副轨。
  ///
  /// [key] 唯一标识一条待播项（音乐用 bookId:epIndex，听书用 rid）。
  /// 同一 key 已经备好（或正在备）时不重复干活；换 key 时先停掉旧轨。
  Future<void> prepareNext(String key, CrossfadeSource source) async {
    if (_disposed || key.isEmpty) return;
    if (_preparedKey == key) return;
    if (_preparing) {
      // 连续两次 prepare：旧的一次即使还在 await，也绝不能抢先标记 prepared。
      _operationGen++;
      _preparing = false;
    }
    // 一次 prepare 只认一个代号：cancel / startCrossfade / promoteGapless
    // 递增 _operationGen 后，旧 prepare 的 await 回调就不再写回状态。
    final gen = ++_operationGen;
    // 只有拿到 deck 所有权的一代才能停掉它；随后 prepare 会立刻接管。
    final ownsDeck = _deckGen == gen || _deck == null;
    if (_crossfading) _stopMix();
    _preparedKey = null;
    _preparing = true;

    final deck = _deck ??= deckFactory();
    _deckGen = gen;
    // 旧 key 的轨还挂在 deck 上：必须等 stop() 完成再 prepare，
    // 否则 stop() 的 just_audio pause()/stop() 会与 setUrl() 竞态。
    if (ownsDeck) {
      try {
        await deck.stop();
      } catch (_) {
        // 停旧轨失败不阻塞新轨准备。
      }
    }
    // 等 prepare 期间若代号作废，只有仍拥有这块 deck 的旧代才能停它 ——
    // 新一代 prepare 已经接管时，旧代停轨会把新歌静音。
    void stopIfStale() {
      if ((_disposed || gen != _operationGen) && _deckGen == gen) {
        unawaited(deck.stop().catchError((Object _) {}));
      }
    }

    try {
      await deck.prepare(source.url, source.headers);
      stopIfStale();
    } catch (_) {
      // 预装载失败：绝不能把 prepared 标记写回去，否则交接时会拿到空轨。
      stopIfStale();
      if (!_disposed && gen == _operationGen) {
        _preparedKey = null;
        _preparing = false;
      }
      return;
    }
    if (_disposed || gen != _operationGen) {
      if (_deckGen == gen) {
        unawaited(deck.stop().catchError((Object _) {}));
      }
      return;
    }
    _preparedKey = key;
    _preparing = false;
  }

  /// 在 [duration] 内按约 50ms 步进驱动等功率双轨重叠混音。
  ///
  /// [onOutgoingVolume] 驱动主轨音量；副轨由本控制器直接 setVolume/play。
  /// [onComplete] 只在混音自然走完时触发一次；[cancel] 之后永不触发。
  /// [onCancel] 仅在混音被 [cancel] 中断时触发，供调用方清理挂起的交接 future。
  void startCrossfade({
    required double targetVolume,
    required Duration duration,
    required void Function(double outVol) onOutgoingVolume,
    required VoidCallback onComplete,
    VoidCallback? onCancel,
  }) {
    if (_disposed) return;
    final deck = _deck;
    if (deck == null || !isPrepared) {
      // 没有副轨可混：让调用方走原来的单轨切歌路径。
      onComplete();
      return;
    }
    if (_crossfading) _stopMix(notifyCancel: true);

    // 预热也可能仍在进行，先作废旧代号，避免混音开始后又把副轨标记成 prepared。
    final gen = ++_operationGen;
    _preparing = false;
    _crossfading = true;
    _activeCancel = onCancel;
    final totalMs = duration.inMilliseconds.clamp(1, maxSeconds * 1000);
    final stopwatch = Stopwatch()..start();
    final volume = targetVolume.clamp(0.0, 1.0);

    unawaited(deck.setVolume(0.0).catchError((Object _) {}));
    onOutgoingVolume(volume);
    unawaited(deck.play().catchError((Object _) {}));

    _timer = Timer.periodic(step, (timer) {
      if (_disposed || gen != _operationGen || _deck == null) {
        timer.cancel();
        return;
      }
      final t = (stopwatch.elapsedMilliseconds / totalMs).clamp(0.0, 1.0);
      final outVol = volume * EqualPowerCrossfade.outgoingGain(t);
      final inVol = volume * EqualPowerCrossfade.incomingGain(t);
      onOutgoingVolume(outVol);
      unawaited(_deck!.setVolume(inVol).catchError((Object _) {}));
      if (t >= 1.0) {
        timer.cancel();
        _timer = null;
        if (_disposed || gen != _operationGen) return;
        _crossfading = false;
        _activeCancel = null;
        // 副轨此刻是唯一发声的轨；保持它继续放，交给调用方把主控切过去。
        unawaited(_deck!.setVolume(volume).catchError((Object _) {}));
        _preparedKey = null;
        onComplete();
      }
    });
  }

  /// 交叉淡化关闭时的无缝衔接：副轨瞬间按目标音量起播。
  ///
  /// 返回是否真的完成了衔接（没有预装载副轨时返回 false）。
  bool promoteGapless({required double targetVolume}) {
    if (_disposed) return false;
    final deck = _deck;
    if (deck == null || !isPrepared) return false;
    if (_crossfading) _stopMix(notifyCancel: true);
    // 作废尚未完成的 prepare / 旧混音，使它们不能覆盖本次衔接的结果。
    _operationGen++;
    _preparing = false;
    final volume = targetVolume.clamp(0.0, 1.0);
    unawaited(deck.setVolume(volume).catchError((Object _) {}));
    unawaited(deck.play().catchError((Object _) {}));
    _preparedKey = null;
    return true;
  }

  void _stopMix({bool notifyCancel = false}) {
    final wasCrossfading = _crossfading;
    _crossfading = false;
    _timer?.cancel();
    _timer = null;
    if (notifyCancel && wasCrossfading) {
      final cb = _activeCancel;
      _activeCancel = null;
      cb?.call();
    }
  }

  /// 用户 pause / seek / 切歌 / dispose 时立即停掉副轨并清理状态。
  void cancel() {
    if (_disposed) return;
    _stopMix(notifyCancel: true);
    _operationGen++;
    _preparing = false;
    _preparedKey = null;
    final deck = _deck;
    if (deck != null) {
      unawaited(deck.stop().catchError((Object _) {}));
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _stopMix();
    _operationGen++;
    _preparing = false;
    _preparedKey = null;
    final deck = _deck;
    _deck = null;
    if (deck != null) {
      try {
        await deck.dispose();
      } catch (_) {}
    }
  }
}
