/// 主题控制器：支持跟随系统（System）、浅色模式（Light）、深色模式（Dark），具备本地持久化。
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeController extends ChangeNotifier {
  ThemeController({ThemeMode initialMode = ThemeMode.system})
    : _themeMode = initialMode;

  static const String _prefKey = 'app.theme_mode';
  ThemeMode _themeMode;

  ThemeMode get themeMode => _themeMode;

  /// 当前设置是否为强制深色
  bool get isDark => _themeMode == ThemeMode.dark;

  /// 当前是否为深色模式（若为跟随系统，则结合当前平台上下文计算）
  bool isDarkMode(BuildContext context) {
    if (_themeMode == ThemeMode.system) {
      return MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    }
    return _themeMode == ThemeMode.dark;
  }

  /// 模式中文文案
  String get modeLabel => switch (_themeMode) {
    ThemeMode.system => '跟随系统',
    ThemeMode.light => '浅色模式',
    ThemeMode.dark => '深色模式',
  };

  static Future<ThemeController> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final modeStr = sp.getString(_prefKey) ?? 'system';
      final mode = switch (modeStr) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      return ThemeController(initialMode: mode);
    } catch (_) {
      return ThemeController(initialMode: ThemeMode.system);
    }
  }

  /// 从磁盘重读主题模式（恢复备份之后用），就地生效。
  Future<void> reload() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final mode = switch (sp.getString(_prefKey) ?? 'system') {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      if (mode == _themeMode) return;
      _themeMode = mode;
      notifyListeners();
    } catch (_) {
      // 同上：读不到就维持当前值。
    }
  }

  /// 顺序轮询切换：跟随系统 -> 浅色模式 -> 深色模式 -> 跟随系统
  void cycleTheme() {
    final next = switch (_themeMode) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    setThemeMode(next);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      final str = switch (mode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      };
      await sp.setString(_prefKey, str);
    } catch (_) {
      // 避免异步持久化异常导致 UI state 回滚或未捕获异常扩散
    }
  }
}
