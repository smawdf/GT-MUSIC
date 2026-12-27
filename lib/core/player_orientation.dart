import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// iOS 27 风格横屏播放页的方向与沉浸式状态管理。
///
/// 单例持有当前意图（[mode] / [immersive]），所有 [SystemChrome] 调用都做
/// 幂等去重：状态没变就不重复打到平台通道，避免横竖屏切换时反复闪烁。
/// 平台通道异常被吞掉，方向控制失败不应让播放页崩溃。
enum PlayerOrientationMode { portraitLocked, autoRotate, landscapeForced }

/// 横屏播放页的方向控制器。
class PlayerOrientation {
  PlayerOrientation._();

  static final PlayerOrientation instance = PlayerOrientation._();

  /// 测试钩子：替换 `SystemChrome.setPreferredOrientations` 的调用。
  @visibleForTesting
  Future<void> Function(List<DeviceOrientation> orientations)?
      setPreferredOrientationsOverride;

  /// 测试钩子：替换 `SystemChrome.setEnabledSystemUIMode` 的调用。
  @visibleForTesting
  Future<void> Function(SystemUiMode mode)? setEnabledSystemUIModeOverride;

  PlayerOrientationMode _mode = PlayerOrientationMode.portraitLocked;
  bool _immersive = false;

  /// 当前方向模式。
  PlayerOrientationMode get mode => _mode;

  /// 是否处于沉浸（sticky）系统 UI 模式。
  bool get immersive => _immersive;

  /// 进入横屏播放页：允许随设备自动旋转（竖 / 左横 / 右横）。
  Future<void> enableNowPlayingAutoRotate() async {
    const target = <DeviceOrientation>[
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ];
    if (_mode == PlayerOrientationMode.autoRotate) return;
    _mode = PlayerOrientationMode.autoRotate;
    await _safeCall(() => _setPreferredOrientations(target));
  }

  /// 强制横屏（左右横），用于横屏播放页的锁定态。
  Future<void> forceLandscape() async {
    const target = <DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ];
    if (_mode == PlayerOrientationMode.landscapeForced) return;
    _mode = PlayerOrientationMode.landscapeForced;
    await _safeCall(() => _setPreferredOrientations(target));
  }

  /// 回到竖屏锁定；[exitImmersive] 为 true 时同步退出沉浸。
  Future<void> lockPortrait({bool exitImmersive = true}) async {
    const target = <DeviceOrientation>[DeviceOrientation.portraitUp];
    if (_mode != PlayerOrientationMode.portraitLocked) {
      _mode = PlayerOrientationMode.portraitLocked;
      await _safeCall(() => _setPreferredOrientations(target));
    }
    if (exitImmersive) {
      await setImmersive(false);
    }
  }

  /// 用户显式进出横屏的切换入口。
  ///
  /// 离开横屏时锁定竖屏（即使手机仍倾斜也保持竖屏），进入时强制横屏。
  Future<void> toggleLandscape({required bool currentlyLandscape}) async {
    if (currentlyLandscape) {
      await lockPortrait(exitImmersive: true);
    } else {
      await forceLandscape();
    }
  }

  /// 切换沉浸（sticky）与 edgeToEdge 系统 UI。
  Future<void> setImmersive(bool enabled) async {
    if (_immersive == enabled) return;
    _immersive = enabled;
    final mode = enabled
        ? SystemUiMode.immersiveSticky
        : SystemUiMode.edgeToEdge;
    await _safeCall(() => _setEnabledSystemUIMode(mode));
  }

  /// 测试重置：清空方向与沉浸状态及测试钩子。
  @visibleForTesting
  void resetForTest() {
    _mode = PlayerOrientationMode.portraitLocked;
    _immersive = false;
    setPreferredOrientationsOverride = null;
    setEnabledSystemUIModeOverride = null;
  }

  Future<void> _setPreferredOrientations(List<DeviceOrientation> orientations) {
    final override = setPreferredOrientationsOverride;
    if (override != null) return override(orientations);
    return SystemChrome.setPreferredOrientations(orientations);
  }

  Future<void> _setEnabledSystemUIMode(SystemUiMode mode) {
    final override = setEnabledSystemUIModeOverride;
    if (override != null) return override(mode);
    return SystemChrome.setEnabledSystemUIMode(mode);
  }

  Future<void> _safeCall(Future<void> Function() call) async {
    try {
      await call();
    } catch (_) {
      // 平台通道不可用（测试 / 桌面 / 嵌入式）时静默降级。
    }
  }
}
