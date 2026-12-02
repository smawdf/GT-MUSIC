import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 音频输出设备类型。与 Android `AudioDeviceInfo.TYPE_*` 一一映射（见
/// `MainActivity.kt` 的 `classifyType`）。
enum AudioOutputType { speaker, bluetooth, wiredHeadset, usb, cast, other }

/// 一路可切换的音频输出设备。
///
/// 平台层把 `AudioManager.getDevices(GET_DEVICES_OUTPUTS)` 的结果转成这张表；
/// Dart 侧只认这几个字段，便于测试注入与序列化。
class AudioOutputDevice {
  const AudioOutputDevice({
    required this.id,
    required this.name,
    required this.type,
    required this.active,
  });

  /// 原生侧给的设备 id（同一设备插拔后 id 可能变，但每次列表里唯一）。
  final String id;

  /// 人话名字，如「手机扬声器」「AirPods Pro」「有线耳机」。
  final String name;

  final AudioOutputType type;

  /// 当前是否正在往外放音。
  final bool active;

  /// 扬声器之外的都算外接设备（播放页据此点亮蓝牙键 / 显示设备名）。
  bool get isExternal => type != AudioOutputType.speaker;

  /// 从原生 MethodChannel / EventChannel 的 Map 解析。
  ///
  /// 类型字符串拼错时退到 [AudioOutputType.other]，绝不抛异常 —— 原生某次
  /// 升级多出一种设备类型，不该把播放页带崩。
  factory AudioOutputDevice.fromMap(Map<dynamic, dynamic> map) {
    final rawType = map['type']?.toString() ?? '';
    return AudioOutputDevice(
      id: (map['id'] ?? '').toString(),
      name: (map['name'] ?? '').toString(),
      type: _parseType(rawType),
      active: map['active'] == true || map['active'] == 1,
    );
  }

  static AudioOutputType _parseType(String raw) => switch (raw) {
    'speaker' => AudioOutputType.speaker,
    'bluetooth' => AudioOutputType.bluetooth,
    'wiredHeadset' => AudioOutputType.wiredHeadset,
    'usb' => AudioOutputType.usb,
    'cast' => AudioOutputType.cast,
    _ => AudioOutputType.other,
  };

  Map<String, Object?> toMap() => <String, Object?>{
    'id': id,
    'name': name,
    'type': type.name,
    'active': active,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AudioOutputDevice &&
          other.id == id &&
          other.name == name &&
          other.type == type &&
          other.active == active;

  @override
  int get hashCode => Object.hash(id, name, type, active);

  @override
  String toString() =>
      'AudioOutputDevice(id: $id, name: $name, type: ${type.name}, active: $active)';
}

/// 平台后端抽象。测试注入内存实现即可覆盖整套 UI，不必碰 MethodChannel。
abstract interface class AudioOutputBackend {
  Future<List<AudioOutputDevice>> listDevices();

  /// 唤起 Android 系统媒体输出面板 / 音频设置。成功返回 true。
  Future<bool> openSystemOutputPicker();

  /// 尝试切到 [deviceId]；不支持时由原生兜底打开系统输出面板。
  Future<bool> selectDevice(String deviceId);

  Stream<List<AudioOutputDevice>> watchDevices();
}

/// 非 Android / 测试环境的默认输出：只留本机扬声器。
const List<AudioOutputDevice> kFallbackAudioOutputs = <AudioOutputDevice>[
  AudioOutputDevice(
    id: 'speaker',
    name: '本机扬声器',
    type: AudioOutputType.speaker,
    active: true,
  ),
];

/// Android 真机那条链路，对应 `MainActivity.kt` 里的
/// `com.yg.gt_listen/audio_output` 与 `com.yg.gt_listen/audio_output_events`。
///
/// 非 Android 平台**绝不**碰这两个通道 —— `flutter test`、桌面、Web 上它们
/// 没有注册，任何一次调用都会抛 `MissingPluginException` / 把错误事件投递进
/// 流里（Windows 的 flutter_tester 上尤其容易卡住）。`_supported` 守卫让这些
/// 环境一律走安全降级。
class PlatformAudioOutputBackend implements AudioOutputBackend {
  const PlatformAudioOutputBackend();

  static const MethodChannel _methods = MethodChannel(
    'com.yg.gt_listen/audio_output',
  );
  static const EventChannel _events = EventChannel(
    'com.yg.gt_listen/audio_output_events',
  );

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  @override
  Future<List<AudioOutputDevice>> listDevices() async {
    if (!_supported) return List<AudioOutputDevice>.from(kFallbackAudioOutputs);
    try {
      final raw = await _methods.invokeMethod<List<dynamic>>('listDevices');
      if (raw == null) return List<AudioOutputDevice>.from(kFallbackAudioOutputs);
      final devices = <AudioOutputDevice>[
        for (final item in raw)
          if (item is Map) AudioOutputDevice.fromMap(item),
      ];
      return devices.isEmpty
          ? List<AudioOutputDevice>.from(kFallbackAudioOutputs)
          : devices;
    } catch (_) {
      return List<AudioOutputDevice>.from(kFallbackAudioOutputs);
    }
  }

  @override
  Future<bool> openSystemOutputPicker() async {
    if (!_supported) return false;
    try {
      final ok = await _methods.invokeMethod<bool>('openSystemPicker');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> selectDevice(String deviceId) async {
    if (!_supported) return false;
    try {
      final ok = await _methods.invokeMethod<bool>('selectDevice', <String, Object?>{
        'deviceId': deviceId,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Stream<List<AudioOutputDevice>> watchDevices() {
    if (!_supported) return const Stream<List<AudioOutputDevice>>.empty();
    return _events
        .receiveBroadcastStream()
        .map((Object? raw) {
          final list = raw is List ? raw : const <Object?>[];
          final devices = <AudioOutputDevice>[
            for (final item in list)
              if (item is Map) AudioOutputDevice.fromMap(item),
          ];
          return devices.isEmpty
              ? List<AudioOutputDevice>.from(kFallbackAudioOutputs)
              : devices;
        })
        // 原生实现缺失时 receiveBroadcastStream 会把错误投进这条流；吞掉，
        // 别让 UI 因为一条暂不可用的 EventChannel 而崩。
        .handleError((Object _) {});
  }
}

/// 播放页 / 音频输出面板共用的状态。
///
/// 构造时可注入 [backend]，测试用内存假后端就能覆盖加载 / 热插拔 / 切换 /
/// 系统面板四种路径，不必 mock 任何平台通道。
class AudioOutputController extends ChangeNotifier {
  AudioOutputController({AudioOutputBackend? backend})
      : _backend = backend ?? const PlatformAudioOutputBackend();

  final AudioOutputBackend _backend;

  List<AudioOutputDevice> _devices = List<AudioOutputDevice>.from(
    kFallbackAudioOutputs,
  );

  /// 当前已知设备列表。未调用 [start] 时是默认本机扬声器。
  List<AudioOutputDevice> get devices => List<AudioOutputDevice>.unmodifiable(
    _devices,
  );

  StreamSubscription<List<AudioOutputDevice>>? _subscription;
  bool _disposed = false;

  /// 当前活跃设备；空列表时造一个占位设备，UI 不必到处判空。
  AudioOutputDevice get activeDevice => _devices.firstWhere(
    (d) => d.active,
    orElse: () => kFallbackAudioOutputs.first,
  );

  /// 是否有外接设备正在放音。
  bool get hasExternalActive => _devices.any((d) => d.active && d.isExternal);

  /// 拉取一次设备列表并订阅热插拔事件。重复调用不会重复订阅。
  Future<void> start() async {
    if (_disposed) return;
    await refresh();
    if (_disposed || _subscription != null) return;
    _subscription = _backend.watchDevices().listen(
      (devices) {
        if (_disposed) return;
        _devices = List<AudioOutputDevice>.from(devices);
        notifyListeners();
      },
      onError: (Object _) {
        // 事件流出错不影响已有列表：下一条合法事件或 refresh 会补回来。
      },
    );
  }

  /// 重新拉取设备列表。
  Future<void> refresh() async {
    if (_disposed) return;
    final devices = await _backend.listDevices();
    if (_disposed) return;
    _devices = List<AudioOutputDevice>.from(devices);
    notifyListeners();
  }

  /// 唤起系统音频输出面板。
  Future<bool> openSystemPicker() => _backend.openSystemOutputPicker();

  /// 切到指定设备。成功后本地立刻标记 active，让面板勾选即时反馈。
  Future<bool> selectDevice(String id) async {
    final ok = await _backend.selectDevice(id);
    if (!ok || _disposed) return ok;
    _devices = <AudioOutputDevice>[
      for (final d in _devices)
        d.id == id
            ? AudioOutputDevice(
                id: d.id,
                name: d.name,
                type: d.type,
                active: true,
              )
            : d.active
                ? AudioOutputDevice(
                    id: d.id,
                    name: d.name,
                    type: d.type,
                    active: false,
                  )
                : d,
    ];
    notifyListeners();
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _subscription = null;
    super.dispose();
  }
}
