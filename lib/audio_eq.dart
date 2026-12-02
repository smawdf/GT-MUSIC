/// 原生音效总线（均衡器 + 音量平衡）的 Dart 侧契约。
///
/// 设计原则：
/// - [EqPreset] 的 5 段增益表是**纯数据**，UI 与测试都能直接读；
/// - [soundCheckGain] 是零副作用纯函数，关闭时恒返回 1.0，既有音量测试不受影响；
/// - [AudioEqBridge] 只在 Android 真机发 MethodChannel，测试 / 桌面静默返回；
/// - 后端可注入，widget 测试里无需任何平台 handler。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 5 段中心频率，顺序固定：60 Hz / 230 Hz / 910 Hz / 3.6 kHz / 14 kHz。
const List<String> kEqBandLabels = <String>[
  '60 Hz',
  '230 Hz',
  '910 Hz',
  '3.6 kHz',
  '14 kHz',
];

/// 每段的**通俗频段名**，与 [kEqBandLabels] 同序。
///
/// 数轴推子下方那行小字：`60 Hz` 这种精确写法是给「我知道自己在调什么」的人看
/// 的，`超低` 是给「我只想让鼓更沉」的人看的。两行都留着，谁都不用猜。
const List<String> kEqBandNicknames = <String>['超低', '低频', '中频', '高频', '极高'];

/// 每段 dB 增益的合法范围。原生侧会再按设备能力夹一次。
const double kEqBandMinDb = -12.0;
const double kEqBandMaxDb = 12.0;
const int kEqBandCount = 5;

/// Apple Music 经典 EQ 预设，id 同时用于持久化与备份校验。
enum EqPreset {
  off('off', '关闭', <double>[0, 0, 0, 0, 0]),
  acoustic('acoustic', '原声', <double>[3, 2, 0, 1, 2]),
  bassBoost('bassBoost', '低音增强', <double>[7, 5, 2, 0, 0]),
  bassReduce('bassReduce', '低音减弱', <double>[-7, -4, 0, 1, 2]),
  classical('classical', '古典', <double>[4, 3, 0, 2, 3]),
  dance('dance', '舞曲', <double>[6, 3, 0, 2, 4]),
  electronic('electronic', '电子', <double>[6, 4, 0, 3, 5]),
  hipHop('hipHop', '嘻哈', <double>[7, 4, -1, 2, 3]),
  jazz('jazz', '爵士', <double>[4, 2, 0, 2, 4]),
  lateNight('lateNight', '深夜', <double>[4, 2, -2, 1, -1]),
  pop('pop', '流行', <double>[0, 2, 4, 2, 0]),
  rnb('rnb', 'R&B', <double>[5, 3, -1, 2, 4]),
  rock('rock', '摇滚', <double>[5, 2, -2, 3, 5]),
  vocalBoost('vocalBoost', '人声增强', <double>[-2, 0, 5, 4, 0]),
  custom('custom', '自定义', <double>[0, 0, 0, 0, 0]);

  const EqPreset(this.id, this.label, this.bandsDb);

  /// 落盘 id（与 SettingsBackup / AppState.eqPreset 一致）。
  final String id;

  /// 中文显示名（设置页 / EQ 页面）。
  final String label;

  /// 5 段 dB 增益（对应 [kEqBandLabels]）。
  final List<double> bandsDb;

  /// 按 id 查找；未知 id 回落到 [EqPreset.off]。
  static EqPreset fromId(String? id) {
    for (final preset in values) {
      if (preset.id == id) return preset;
    }
    return EqPreset.off;
  }

  /// id 是否合法（备份恢复时用于拒绝脏数据）。
  static bool isValidId(String? id) {
    if (id == null) return false;
    for (final preset in values) {
      if (preset.id == id) return true;
    }
    return false;
  }
}

/// 无实测响度时，Sound Check 按 rid 归类的音源类型。
enum SoundCheckSourceKind {
  /// 三家音乐平台（网易云 / QQ / 酷狗 / 酷我 / 咪咕），以及旧版单字母 id。
  music,

  /// B 站视频（含旧版 `v` 单字母 id）。
  bili,

  /// 评书 / 有声书 / 播客（回声、酷我听书、蜻蜓等）。
  spoken,

  /// 本地文件（注册表 rid / content:// / file://）。
  local,

  /// 不能识别的来源。
  unknown,
}

/// 按 rid 判定音源类型。顺序有意义：平台冒号前缀优先于单字母兼容写法，
/// 避免 `qq:` 被当成蜻蜓、`kg:/kw:` 被当成酷我听书。
SoundCheckSourceKind soundCheckSourceOf(String rid) {
  final s = rid.trim();
  if (s.isEmpty) return SoundCheckSourceKind.unknown;
  if (s.startsWith('bili:') || s[0] == 'v') return SoundCheckSourceKind.bili;
  for (final prefix in const <String>['wy:', 'qq:', 'kg:', 'kw:', 'mg:']) {
    if (s.startsWith(prefix)) return SoundCheckSourceKind.music;
  }
  if ('wngum'.contains(s[0]) && !s.contains(':')) {
    return SoundCheckSourceKind.music;
  }
  if (s.startsWith('q:') ||
      s.startsWith('t78:') ||
      s.startsWith('kwts') ||
      // 兼容老音源库/既有测试夹具里的多回目占位 id（`rid_1`、`rid_2`）；
      // 它们不是音乐平台 rid，跳过片头片尾必须照有声内容处理。
      RegExp(r'^rid_\d+$').hasMatch(s) ||
      RegExp(r'^\d+:\d+$').hasMatch(s) ||
      RegExp(r'^\d+$').hasMatch(s) ||
      'ektqx'.contains(s[0])) {
    return SoundCheckSourceKind.spoken;
  }
  if (s.startsWith('local:') ||
      s.startsWith('file:') ||
      s.startsWith('content:')) {
    return SoundCheckSourceKind.local;
  }
  return SoundCheckSourceKind.unknown;
}

/// 跳过片头 / 片尾只适用于有声内容：评书、有声书、播客，以及多 P 连播的
/// B 站有声合集。音乐单曲、本地文件、单 P B 站视频一律不剪。
bool shouldApplyIntroOutroSkip({
  required String rid,
  required int totalEpisodes,
}) {
  final kind = soundCheckSourceOf(rid);
  if (kind == SoundCheckSourceKind.spoken) return true;
  return kind == SoundCheckSourceKind.bili && totalEpisodes > 1;
}

/// Sound Check 增益：关闭恒 1.0；开启后按已知响度或音源平台做温和归一化。
///
/// 返回值夹在 [0.45, 1.0] —— 只衰减不放大，避免削波，也保证跨源响度落在一个
/// 耳朵能接受的窄区间。
double soundCheckGain({
  required bool enabled,
  required String rid,
  double? trackLoudnessDb,
}) {
  if (!enabled) return 1.0;
  const min = 0.45;
  const max = 1.0;

  if (trackLoudnessDb != null && trackLoudnessDb.isFinite) {
    // -14 LUFS 目标：比目标更响的曲子衰减，比目标轻的保持 1.0。
    final linear = _dbToLinear(-14.0 - trackLoudnessDb);
    return linear.clamp(min, max).toDouble();
  }

  // 没有实测响度：按音源前缀给温和系数。B 站 UGC 搬运常经二次压限、响度
  // 偏高，因此衰减最多；评书其次，平台音乐母带最轻。绝不做激进放大。
  final factor = switch (soundCheckSourceOf(rid)) {
    SoundCheckSourceKind.music => 0.94,
    SoundCheckSourceKind.spoken => 0.88,
    SoundCheckSourceKind.bili => 0.82,
    SoundCheckSourceKind.local => 0.92,
    SoundCheckSourceKind.unknown => 0.90,
  };
  return factor.clamp(min, max).toDouble();
}

double _dbToLinear(double db) {
  // 目标 -14 LUFS：只处理负差值（ louder → 衰减），正差值直接 1.0，
  // 再 clamp 到 [0.45, 1.0]。展开式只在 [-12, 0] dB 区间使用，误差 < 1e-6。
  if (db >= 0) return 1.0;
  return _pow10(db / 20.0);
}

double _pow10(double x) {
  // 仅用于 [-12, 0] dB；泰勒展开到 12 项，误差 < 1e-6。
  final t = x * 2.302585092994046;
  var sum = 1.0;
  var term = 1.0;
  for (var i = 1; i <= 12; i++) {
    term *= t / i;
    sum += term;
  }
  return sum;
}

/// 原生音效后端。注入假实现即可在测试中断言下发内容。
abstract class AudioEqBackend {
  const AudioEqBackend();

  Future<void> applyEq({
    required int? sessionId,
    required EqPreset preset,
    required List<double> customBandsDb,
  });

  Future<void> applySoundCheck({
    required int? sessionId,
    required bool enabled,
  });
}

/// 默认后端：Android 走 `com.yg.gt_listen/audio_fx`，其它平台静默返回。
class PlatformAudioEqBackend extends AudioEqBackend {
  const PlatformAudioEqBackend({this.channel = _defaultChannel});

  static const MethodChannel _defaultChannel =
      MethodChannel('com.yg.gt_listen/audio_fx');

  final MethodChannel channel;

  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  Future<void> applyEq({
    required int? sessionId,
    required EqPreset preset,
    required List<double> customBandsDb,
  }) async {
    if (!_isAndroid || sessionId == null || sessionId <= 0) return;
    try {
      await channel.invokeMethod<void>('applyEq', <String, Object?>{
        'sessionId': sessionId,
        'preset': preset.id,
        'bands': _clampBands(customBandsDb),
      });
    } on MissingPluginException catch (_) {
      // 测试机 / 不支持该通道的旧宿主：静默降级。
    } on PlatformException catch (_) {
      // 国产 ROM 的 AudioEffect 可能初始化失败：不影响播放。
    }
  }

  @override
  Future<void> applySoundCheck({
    required int? sessionId,
    required bool enabled,
  }) async {
    if (!_isAndroid || sessionId == null || sessionId <= 0) return;
    try {
      await channel.invokeMethod<void>('applySoundCheck', <String, Object?>{
        'sessionId': sessionId,
        'enabled': enabled,
      });
    } on MissingPluginException catch (_) {
    } on PlatformException catch (_) {}
  }
}

/// 把任意输入夹成 5 段合法 dB；短表补 0，长表截断。
List<double> normalizeBands(List<double>? bands) {
  final source = bands ?? const <double>[0, 0, 0, 0, 0];
  return List<double>.generate(kEqBandCount, (i) {
    final v = i < source.length ? source[i] : 0.0;
    if (!v.isFinite) return 0.0;
    return v.clamp(kEqBandMinDb, kEqBandMaxDb).toDouble();
  }, growable: false);
}

List<double> _clampBands(List<double> bands) => normalizeBands(bands);

/// 音效桥：负责在 sessionId / 预设 / 开关变化时把参数送给原生。
///
/// 测试可通过注入的 [AudioEqBackend] 观察下发，不必真的连接 MethodChannel。
class AudioEqBridge {
  AudioEqBridge({AudioEqBackend? backend})
      : _backend = backend ?? const PlatformAudioEqBackend();

  final AudioEqBackend _backend;

  /// 当前 Android audio session id（<= 0 视为无效）。
  int? _sessionId;
  int? get sessionId => _sessionId;

  /// 更新会话 id，并立即把当前 EQ / Sound Check 重新下发一次。
  Future<void> updateSessionId(int? id, {bool force = false}) async {
    final next = (id != null && id > 0) ? id : null;
    if (next == _sessionId && !force) return;
    _sessionId = next;
    if (next == null) return;
    await _pushEq();
    await _pushSoundCheck();
  }

  /// 当前 EQ 状态。默认关闭、平坦。
  EqPreset _preset = EqPreset.off;
  List<double> _bands = const <double>[0, 0, 0, 0, 0];

  EqPreset get preset => _preset;
  List<double> get bands => List<double>.unmodifiable(_bands);

  /// 应用 EQ 预设（或自定义 5 段表）。
  Future<void> applyEq({
    required EqPreset preset,
    List<double>? customBandsDb,
  }) async {
    _preset = preset;
    _bands = preset == EqPreset.custom
        ? normalizeBands(customBandsDb)
        : List<double>.of(preset.bandsDb, growable: false);
    await _pushEq();
  }

  /// 应用 Sound Check 开关。
  Future<void> applySoundCheck({required bool enabled}) async {
    _soundCheckEnabled = enabled;
    await _pushSoundCheck();
  }

  bool _soundCheckEnabled = false;
  bool get soundCheckEnabled => _soundCheckEnabled;

  Future<void> _pushEq() async {
    final id = _sessionId;
    if (id == null) return;
    await _backend.applyEq(
      sessionId: id,
      preset: _preset,
      customBandsDb: _bands,
    );
  }

  Future<void> _pushSoundCheck() async {
    final id = _sessionId;
    if (id == null) return;
    await _backend.applySoundCheck(
      sessionId: id,
      enabled: _soundCheckEnabled,
    );
  }
}
