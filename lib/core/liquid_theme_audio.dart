// ignore_for_file: prefer_initializing_formals
/// 液体主题切换同步音效适配器与状态机控制器。
///
/// 核心纪律：
/// 1. 默认关闭（`enabled = false`），开关与音量由调用方或 `SkinController` 持久化记忆；
/// 2. 仅在用户主动交互时解锁/初始化音频后端，绝不自动播放；
/// 3. 严格由动画真实帧进度 [LiquidRevealFrame] 驱动阶段触发，不用固定延时模拟同步；
/// 4. 单次会话内每个阶段最多触发一次；重复点击立刻中断旧声道，绝不叠加；
/// 5. 正常完成允许柔和短收尾；中断、静音、音量归零、进入后台或卸载时立即停声清源，
///    且绝不误播完成收尾声；
/// 6. 减少动态效果模式跳过长流水，开启音效时只播放简短切换反馈；
/// 7. 音频不可用或播放异常时静默降级，主题切换始终正常完成。
library;

import 'dart:async';

import 'liquid_reveal_path.dart';
import 'liquid_sound_backend.dart';
import 'liquid_sound_synth.dart';

/// 可插拔音效适配接口：调用方可以只用液体动画（传 `null`），也可接入自定义音效实现。
abstract class LiquidThemeAudioAdapter {
  /// 当前音效是否开启。
  bool get enabled;

  /// 当前音量 `[0.0, 1.0]`。
  double get volume;

  /// 用户交互触发一次新的液体切换会话时调用（允许懒解锁音频上下文）。
  void onSessionStart(LiquidRevealDirection direction);

  /// 动画单帧推进时调用：依据真实阶段触发滴落、水花和连续流水并随液位调节。
  void onFrame(LiquidRevealFrame frame);

  /// 动画正常完成（覆盖全屏）：收尾连续流水并播放简短柔和完成声。
  void onCompleted(LiquidRevealDirection direction);

  /// 动画被中断（重复点击、窗口变化、进入后台、组件卸载）：立刻停声，不播完成提示。
  void onInterrupted();

  /// 减少动态效果或跳过动画时的轻量反馈：跳过长流水，仅在开启音效时播简短反馈。
  void onReducedMotionSwitch(LiquidRevealDirection direction);

  /// 用户点击试听按钮时的简短音效预览。
  Future<void> previewSample(LiquidRevealDirection direction);

  /// 停止所有声音并清理连接。
  Future<void> stopAll();

  /// 释放底层音频资源。
  Future<void> dispose();
}

/// 默认液体音效控制器：将动画帧阶段同步映射到 [LiquidAudioBackend]。
class LiquidThemeAudioController implements LiquidThemeAudioAdapter {
  LiquidThemeAudioController({
    LiquidAudioBackend? backend,
    bool enabled = false,
    double volume = defaultVolume,
  }) : _backend = backend ?? createDefaultLiquidAudioBackend(),
       _enabled = enabled,
       _volume = volume.clamp(0.0, 1.0);

  /// 默认音量：轻柔克制，避免突兀或盖过内容。
  static const double defaultVolume = 0.65;

  final LiquidAudioBackend _backend;
  bool _enabled;
  double _volume;
  bool _disposed = false;

  int _sessionId = 0;
  bool _sessionActive = false;
  bool _flowRunning = false;
  LiquidRevealDirection _activeDirection = LiquidRevealDirection.toDark;
  final Set<LiquidSoundStage> _triggeredStages = <LiquidSoundStage>{};

  @override
  bool get enabled => _enabled;

  @override
  double get volume => _volume;

  /// 当前是否允许出声（未销毁 + 已开启 + 音量 > 0）。
  bool get canAudiblyPlay => !_disposed && _enabled && _volume > 0.001;

  /// 同步开关与音量设置：关闭或音量归零时立刻停声并清理音源连接。
  void configure({bool? enabled, double? volume}) {
    final bool nextEnabled = enabled ?? _enabled;
    final double nextVolume = (volume ?? _volume).clamp(0.0, 1.0);
    final bool turnedOff = !nextEnabled || nextVolume <= 0.001;
    _enabled = nextEnabled;
    _volume = nextVolume;
    if (turnedOff) {
      _flowRunning = false;
      _sessionActive = false;
      _triggeredStages.clear();
      unawaited(_safeStopAll());
    }
  }

  @override
  void onSessionStart(LiquidRevealDirection direction) {
    if (_disposed) return;
    // 每次新会话先自增代数并立刻止住前一次残留声音，确保重复点击不叠加。
    _sessionId++;
    _activeDirection = direction;
    _triggeredStages.clear();
    _flowRunning = false;
    _sessionActive = canAudiblyPlay;
    unawaited(_safeStopAll());
    if (_sessionActive) {
      unawaited(_safeUnlock());
    }
  }

  @override
  void onFrame(LiquidRevealFrame frame) {
    if (!_sessionActive || !canAudiblyPlay) return;
    final int sid = _sessionId;
    final LiquidRevealDirection dir = frame.direction;

    // 阶段 1：开始流出 -> 短促滴落/倾倒声（每会话仅触发一次）
    if (frame.phase == LiquidRevealPhase.pouring ||
        frame.phase == LiquidRevealPhase.impact ||
        frame.phase == LiquidRevealPhase.rising) {
      if (_triggeredStages.add(LiquidSoundStage.pour)) {
        unawaited(_safePlayOneShot(sid, LiquidSoundStage.pour, dir, _volume));
      }
    }

    // 阶段 2：落到底部 -> 轻微水花声（每会话仅触发一次）
    if (frame.phase == LiquidRevealPhase.impact ||
        frame.phase == LiquidRevealPhase.rising) {
      if (_triggeredStages.add(LiquidSoundStage.splash)) {
        unawaited(
          _safePlayOneShot(sid, LiquidSoundStage.splash, dir, _volume * 0.92),
        );
      }
    }

    // 阶段 3：液面上涨 -> 低音量连续流水声，并随真实液位调制
    if (frame.phase == LiquidRevealPhase.rising) {
      if (_triggeredStages.add(LiquidSoundStage.flow)) {
        _flowRunning = true;
        unawaited(_safeStartFlow(sid, dir, _volume * 0.62));
      } else if (_flowRunning) {
        try {
          _backend.updateFlow(frame.waveLevel, _volume * 0.62);
        } catch (_) {}
      }
    }

    // 阶段 4 前奏：进入收平段提前轻收连续流水，为收尾留出干净空间
    if (frame.phase == LiquidRevealPhase.settling && _flowRunning) {
      _flowRunning = false;
      unawaited(_safeStopFlow(fadeOut: true));
    }
  }

  @override
  void onCompleted(LiquidRevealDirection direction) {
    if (!_sessionActive) return;
    final int sid = _sessionId;
    _sessionActive = false;
    if (_flowRunning) {
      _flowRunning = false;
      unawaited(_safeStopFlow(fadeOut: true));
    }
    if (!canAudiblyPlay) return;
    if (_triggeredStages.add(LiquidSoundStage.settle)) {
      unawaited(
        _safePlayOneShot(sid, LiquidSoundStage.settle, direction, _volume * 0.85),
      );
    }
  }

  @override
  void onInterrupted() {
    // 推进会话代数：仍在异步解锁的旧请求返回后看到代数变化会直接放弃播放。
    _sessionId++;
    _sessionActive = false;
    _flowRunning = false;
    _triggeredStages.clear();
    unawaited(_safeStopAll());
  }

  @override
  void onReducedMotionSwitch(LiquidRevealDirection direction) {
    _sessionId++;
    _sessionActive = false;
    _flowRunning = false;
    _triggeredStages.clear();
    unawaited(_safeStopAll());
    if (!canAudiblyPlay) return;
    final int sid = _sessionId;
    unawaited(
      _unlockAndPlay(
        sid,
        LiquidSoundStage.reducedTick,
        direction,
        _volume * 0.85,
      ),
    );
  }

  @override
  Future<void> previewSample(LiquidRevealDirection direction) async {
    if (_disposed) return;
    final double previewVol = _volume > 0.001 ? _volume : defaultVolume;
    _sessionId++;
    _sessionActive = false;
    _flowRunning = false;
    _triggeredStages.clear();
    final int sid = _sessionId;
    await _safeStopAll();
    final bool ok = await _safeUnlock();
    if (!ok || _disposed || sid != _sessionId) return;
    // 简短试听：按当前音色播放水滴起流声，绝不叠加也不强行起长流水。
    await _safePlayOneShot(sid, LiquidSoundStage.pour, direction, previewVol);
  }

  @override
  Future<void> stopAll() async {
    _sessionId++;
    _sessionActive = false;
    _flowRunning = false;
    _triggeredStages.clear();
    await _safeStopAll();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _sessionId++;
    _sessionActive = false;
    _flowRunning = false;
    _triggeredStages.clear();
    try {
      await _backend.stopAll();
      await _backend.dispose();
    } catch (_) {}
  }

  // ── 容错保护包装 ──────────────────────────────────────────────────────────

  Future<bool> _safeUnlock() async {
    if (_disposed) return false;
    try {
      return await _backend.unlock();
    } catch (_) {
      return false;
    }
  }

  Future<void> _unlockAndPlay(
    int sid,
    LiquidSoundStage stage,
    LiquidRevealDirection direction,
    double volume,
  ) async {
    final bool ok = await _safeUnlock();
    if (!ok || _disposed || sid != _sessionId) return;
    await _safePlayOneShot(sid, stage, direction, volume);
  }

  Future<void> _safePlayOneShot(
    int sid,
    LiquidSoundStage stage,
    LiquidRevealDirection direction,
    double volume,
  ) async {
    if (_disposed || sid != _sessionId || volume <= 0.001) return;
    try {
      await _backend.playOneShot(stage, direction, volume);
    } catch (_) {}
  }

  Future<void> _safeStartFlow(
    int sid,
    LiquidRevealDirection direction,
    double volume,
  ) async {
    if (_disposed || sid != _sessionId || !_flowRunning || volume <= 0.001) {
      return;
    }
    try {
      await _backend.startFlow(direction, volume);
    } catch (_) {
      _flowRunning = false;
    }
  }

  Future<void> _safeStopFlow({required bool fadeOut}) async {
    try {
      await _backend.stopFlow(fadeOut: fadeOut);
    } catch (_) {}
  }

  Future<void> _safeStopAll() async {
    try {
      await _backend.stopAll();
    } catch (_) {}
  }

  /// 当前最近一次会话的方向（供调试与测试观察）。
  LiquidRevealDirection get activeDirection => _activeDirection;
}
