import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 系统媒体音量的后端抽象。
///
/// 抽出这一层的唯一理由是**测试与平台差异**：`flutter test`、桌面、Web 上都
/// 没有 Android 那侧的 MethodChannel / EventChannel，任何一次调用都会抛
/// `MissingPluginException`。有了接口，单测可以注一个内存假后端（读到写到的
/// 值都能立刻断言），真机仍然走 [PlatformVolumeBackend]。
abstract interface class SystemVolumeBackend {
  /// 读当前媒体音量（0..1）。平台不可用 / 没有这条链路时返回 null。
  Future<double?> read();

  /// 写媒体音量（0..1）。
  ///
  /// 返回 false = 这条链路不存在（非 Android、插件缺失、平台异常），
  /// 调用方据此退回应用自己的播放音量。
  Future<bool> write(double volume);

  /// 外部音量变化（实体音量键、系统设置、别的应用改的）。
  Stream<double> watch();
}

/// Android 真机那条链路，对应 `MainActivity.kt` 里的
/// `com.yg.gt_listen/volume`（方法）与 `com.yg.gt_listen/volume_events`（事件流）。
///
/// 非 Android 平台不会注册这两个通道：`invokeMethod` 抛
/// [MissingPluginException]，事件流把同一个异常投递到 `onError`。这里一律吞掉
/// 并回报「不可用」，绝不把异常漏给页面 —— Web / 桌面 / 测试环境都靠这一条活下来。
class PlatformVolumeBackend implements SystemVolumeBackend {
  const PlatformVolumeBackend();

  static const MethodChannel _methods = MethodChannel(
    'com.yg.gt_listen/volume',
  );
  static const EventChannel _events = EventChannel(
    'com.yg.gt_listen/volume_events',
  );

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  @override
  Future<double?> read() async {
    if (!_supported) return null;
    try {
      final v = await _methods.invokeMethod<num>('getVolume');
      return v?.toDouble().clamp(0.0, 1.0);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<bool> write(double volume) async {
    if (!_supported) return false;
    try {
      await _methods.invokeMethod<void>('setVolume', <String, Object?>{
        'volume': volume.clamp(0.0, 1.0),
      });
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Stream<double> watch() {
    if (!_supported) return const Stream<double>.empty();
    return _events
        .receiveBroadcastStream()
        .map((Object? raw) {
          final v = raw is num ? raw.toDouble() : 0.0;
          return v.clamp(0.0, 1.0);
        })
        // 没有原生实现时 `receiveBroadcastStream` 会把 MissingPluginException
        // 投进这条流；静默吞掉，UI 继续用本地值。
        .handleError((Object _) {});
  }
}

/// 播放页音量条的「系统媒体音量」桥。
///
/// 两条路，同一个 UI：
/// - **Android 真机**：读写 `AudioManager.STREAM_MUSIC`（`MainActivity.kt`），
///   实体音量键的变化经 EventChannel 推回来，页面上那条轨道与系统音量双向同步；
/// - **其它平台 / 测试环境**：读不到系统音量就保持 [initialVolume]，写入失败
///   就退回 [fallback]（页面传 `player.setVolume`，它再落到 `state.volume`），
///   改的是应用自己的播放音量。
///
/// 拖动期间不接系统回调（[_holding]）：我们自己写出去的值会立刻触发一条
/// `VOLUME_CHANGED_ACTION`，它绕一圈回到 Dart 时手指已经又拖了两三帧，不挡的话
/// 音量条会被旧值一下一下拽回去。松手时 [endUserInteraction] 回读一次真实档位
/// （Android 是按档位量化的，回读才能让 UI 与系统完全一致）。
class SystemVolumeBridge extends ChangeNotifier {
  SystemVolumeBridge({
    SystemVolumeBackend? backend,
    this.fallback,
    double initialVolume = 1.0,
    this.throttle = const Duration(milliseconds: 40),
  }) : _backend = backend ?? const PlatformVolumeBackend(),
       _volume = initialVolume.clamp(0.0, 1.0);

  /// 平台不可用时把音量交给应用自己（`player.setVolume` → `state.volume`）。
  final Future<void> Function(double volume)? fallback;

  /// 拖动时下发的节流窗口。
  ///
  /// `setStreamVolume` 每调一次都会发一条系统广播，60fps 一拍一次太重；
  /// 40ms 约等于一帧半，手感仍然是跟手的。松手时补发最后一帧，所以拖动过程中
  /// 被丢掉的中间值不会影响落点。
  final Duration throttle;

  final SystemVolumeBackend _backend;

  double _volume;
  bool _started = false;
  bool _disposed = false;

  /// 手指按住（拖动 / 点轨道）：这期间的系统回调一律丢掉。
  bool _holding = false;

  /// 正在回读系统音量：这期间的回调同样是我们自己写出去的回声。
  bool _syncing = false;

  /// 回读期间又被要求再读一次（松手发生在一次回读的路上的常见情况）。
  bool _syncAgain = false;

  /// 本地写入代数：回读是异步的，读的路上用户可能又改了音量。只有代数没变
  /// 的那次回读才允许覆盖 UI（否则松手瞬间会被一个旧档位拽回去）。
  int _volumeGen = 0;

  StreamSubscription<double>? _events;
  DateTime? _lastWrite;
  double? _queued;

  /// 当前音量（0..1）。UI 直接读它；拖动时它也是先落地的那个值。
  double get volume => _volume;

  /// 接上事件流并读一次初值。重复调用无副作用（只跑一次）。
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _events = _backend.watch().listen(
      _onExternal,
      // 没有原生实现时这里收到的是 MissingPluginException —— 静默降级。
      onError: (Object _) {},
    );
    unawaited(sync());
  }

  /// 回读系统音量。平台不可用（返回 null）时什么都不改。
  Future<void> sync() async {
    if (_disposed) return;
    if (_syncing) {
      // 已经有一次回读在路上（例如页面刚挂载时那次）：标记一下，等它回来
      // 再补一次 —— 否则「松手后同步真实档位」会被吞掉。
      _syncAgain = true;
      return;
    }
    _syncing = true;
    final gen = _volumeGen;
    try {
      final v = await _backend.read();
      // 读回来的路上用户又改过（或手指还按着）：以本地值为准，别拿旧档位
      // 把轨道拽回去。
      if (v != null && gen == _volumeGen && !_holding) _apply(v);
    } finally {
      _syncing = false;
      if (_syncAgain && !_disposed) {
        _syncAgain = false;
        unawaited(sync());
      }
    }
  }

  /// 手指按住：开始忽略系统回调。
  void beginUserInteraction() {
    if (_disposed) return;
    _holding = true;
  }

  Future<void> _lastSend = Future<void>.value();

  /// 松手：补发最后一帧被节流掉的写入，等写入落地后再回读一次系统真实档位。
  void endUserInteraction() {
    if (_disposed) return;
    _holding = false;
    final pending = _queued;
    _queued = null;
    if (pending != null) {
      _lastWrite = DateTime.now();
      _lastSend = _send(pending);
    }
    unawaited(_lastSend.whenComplete(sync));
  }

  /// 改音量（0..1）：本地状态立刻跟手，写入按 [throttle] 节流。
  ///
  /// [flush] = true 表示这一次必须立刻下发（点喇叭的一步、拖动松手），
  /// 不走节流窗口 —— 否则「点一下」在窗口内会被排到下一帧，手感上像没按。
  void setVolume(double v, {bool flush = false}) {
    if (_disposed) return;
    final next = v.clamp(0.0, 1.0);
    _volumeGen++;
    final changed = (next - _volume).abs() > 0.0001;
    _volume = next;
    if (changed) notifyListeners();
    if (flush) {
      _lastWrite = DateTime.now();
      _queued = null;
      _lastSend = _send(next);
    } else {
      _write(next);
    }
  }

  /// 相对改：【delta】> 0 加、< 0 减，落点夹在 0..1。
  void stepBy(double delta, {bool flush = true}) =>
      setVolume(_volume + delta, flush: flush);

  void _write(double v) {
    final now = DateTime.now();
    final last = _lastWrite;
    if (last != null && now.difference(last) < throttle) {
      // 拖动中的中间值不逐帧下发，只留最后一帧（松手时补发）。
      _queued = v;
      return;
    }
    _lastWrite = now;
    _queued = null;
    _lastSend = _send(v);
  }

  Future<void> _send(double v) async {
    if (_disposed) return;
    var ok = false;
    try {
      ok = await _backend.write(v);
    } catch (_) {
      ok = false;
    }
    if (ok || _disposed) return;
    try {
      await fallback?.call(v);
    } catch (_) {
      // 降级回调自己失败也不许把页面带崩：音量条已经画到了目标值。
    }
  }

  void _onExternal(double v) {
    if (_disposed || _holding || _syncing) return;
    _apply(v);
  }

  void _apply(double v) {
    if (_disposed) return;
    final next = v.clamp(0.0, 1.0);
    if ((next - _volume).abs() < 0.0005) return;
    _volume = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    // 事件流要显式取消：EventChannel 的广播流在最后一个监听者离开时才会
    // 调原生 onCancel，不然 MainActivity 里那个 receiver 会一直挂着。
    unawaited(_events?.cancel());
    _events = null;
    super.dispose();
  }
}
