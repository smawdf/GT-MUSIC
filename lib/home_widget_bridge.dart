import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 桌面小组件某一刻的完整快照。不可变，值相等用于节流去重。
class HomeWidgetState {
  const HomeWidgetState({
    required this.title,
    required this.artist,
    required this.playing,
    required this.accentColor,
    this.coverPath = '',
    this.hasTrack = false,
  });

  final String title;
  final String artist;
  final bool playing;

  /// 0xAARRGGBB，原生侧按 Android Color 解释。
  final int accentColor;
  final String coverPath;
  final bool hasTrack;

  Map<String, Object> toMap() => <String, Object>{
    'title': title,
    'artist': artist,
    'playing': playing,
    'accentColor': accentColor,
    'coverPath': coverPath,
    'hasTrack': hasTrack,
  };

  @override
  bool operator ==(Object other) =>
      other is HomeWidgetState &&
      other.title == title &&
      other.artist == artist &&
      other.playing == playing &&
      other.accentColor == accentColor &&
      other.coverPath == coverPath &&
      other.hasTrack == hasTrack;

  @override
  int get hashCode => Object.hash(
    title,
    artist,
    playing,
    accentColor,
    coverPath,
    hasTrack,
  );
}

/// 小组件按钮动作。
enum HomeWidgetAction { prev, toggle, next }

/// 小组件原生通道。测试可注入假实现，不必开平台通道。
abstract interface class HomeWidgetBackend {
  Future<void> push(HomeWidgetState state);

  void setActionHandler(void Function(HomeWidgetAction action)? handler);
}

const String _homeWidgetChannelName = 'com.yg.gt_listen/home_widget';

/// 小组件卡片深色底的近似色（#212124）。
const int _kWidgetBackground = 0xFF212124;

/// Apple Music 绯红：对比度不足时的回退主色。
const int kHomeWidgetFallbackAccent = 0xFFFA2D48;

/// WCAG 相对亮度（输入为 0xAARRGGBB）。
double _relativeLuminance(int argb) {
  double channel(int shift) {
    final c = ((argb >> shift) & 0xFF) / 255.0;
    return c <= 0.03928
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0);
}

/// 小组件强调色：与深色底对比度不足 3:1 时回落到 Apple Music 绯红，
/// 否则原样返回。`Color` 是 Flutter 核心类型，本函数不依赖 BuildContext。
int homeWidgetAccent(Color accent) {
  final a = accent.toARGB32();
  final l1 = _relativeLuminance(a);
  final l2 = _relativeLuminance(_kWidgetBackground);
  final hi = l1 > l2 ? l1 : l2;
  final lo = l1 > l2 ? l2 : l1;
  final contrast = (hi + 0.05) / (lo + 0.05);
  return contrast < 3 ? kHomeWidgetFallbackAccent : a;
}

class PlatformHomeWidgetBackend implements HomeWidgetBackend {
  PlatformHomeWidgetBackend({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_homeWidgetChannelName);

  /// Windows / Web 上 flutter_tester 没有注册通道：直接 no-op。
  static bool get _supported => !kIsWeb && Platform.isAndroid;

  final MethodChannel _channel;

  @override
  Future<void> push(HomeWidgetState state) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('update', state.toMap());
    } catch (_) {
      // 小组件刷新失败不该影响播放。
    }
  }

  @override
  void setActionHandler(void Function(HomeWidgetAction action)? handler) {
    if (!_supported) return;
    _channel.setMethodCallHandler(
      handler == null
          ? null
          : (call) async {
              if (call.method != 'action') return;
              final raw = '${call.arguments}';
              final action = switch (raw) {
                'prev' => HomeWidgetAction.prev,
                'toggle' => HomeWidgetAction.toggle,
                'next' => HomeWidgetAction.next,
                _ => null,
              };
              if (action != null) handler(action);
            },
    );
  }
}

/// 对上层的稳定接口：相同状态只推一次，动作回调一个入口分发。
class HomeWidgetBridge {
  HomeWidgetBridge({HomeWidgetBackend? backend, this.enabled = true})
    : _backend = backend ?? PlatformHomeWidgetBackend();

  final bool enabled;

  final HomeWidgetBackend _backend;
  HomeWidgetState? _last;

  Future<void> push(HomeWidgetState state) async {
    if (!enabled) return;
    if (state == _last) return;
    _last = state;
    await _backend.push(state);
  }

  void bindActions(void Function(HomeWidgetAction action) onAction) {
    if (!enabled) return;
    _backend.setActionHandler(onAction);
  }

  void dispose() {
    _backend.setActionHandler(null);
  }
}
