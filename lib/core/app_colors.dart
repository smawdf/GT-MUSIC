import 'package:flutter/material.dart';

/// 全站颜色只有一个来源。
///
/// 之前同一个语义散成好几套字面量：强调红有 `0xFFE05672`（11 处）、
/// `CozyPalette.primary`（`0xFFFF3B6B`）和每本书的封面 accent；
/// 墨色有 `0xFF1F2329` / `0xFF16181F` / `0xFF14161D`；次级灰有
/// `0xFF646A73` / `0xFF6B7280` / `0xFF8F959E` / `0xFF5F656E` 四种。
/// 改一个色调要全仓搜索，而"同一个灰"在不同文件里并不真是同一个灰。
///
/// 这里只留语义名。**封面 accent 不是这里的颜色**：它是每本书自己的语气色，
/// 只用于"这本书正在播放"这类语境（进度、波形、迷你条封面环），不做按钮底色。
class AppColors {
  const AppColors._();

  /// 品牌强调：唯一允许做按钮底 / 选中态的那一支。
  ///
  /// 与 `CozyPalette.primary` 同一个值 —— 两处曾经是两种红，
  /// 玻璃底栏按主题取一套、按钮按另一套取一套，同屏能看出色相差。
  static const Color brand = Color(0xFFE05672);

  /// 纸面：浅色主题的页底、卡片底、渐变兜底色。
  static const Color paper = Color(0xFFF7F4F1);

  /// 深色主题的页底。
  static const Color paperDark = Color(0xFF0A0C11);

  /// 三级墨色：标题 / 次级正文 / 说明与占位。
  ///
  /// 对比度按纸面 #F7F4F1 标定：ink 15.4:1、inkMuted 5.0:1、inkFaint 4.0:1。
  /// inkFaint 只给 ≥12px 的非正文（角标、占位符），正文一律用 inkMuted。
  /// `test/contrast_test.dart` 复算这条线。
  static const Color ink = Color(0xFF1F2329);
  static const Color inkMuted = Color(0xFF5F656E);
  static const Color inkFaint = Color(0xFF767E88);

  /// 提示与错误。
  static const Color warn = Color(0xFFFFB340);
  static const Color warnInk = Color(0xFFFFF0D0);
  static const Color danger = Color(0xFFE54848);

  /// 语义取色：深浅两套按同一语义给值，调用点不必到处写三元。
  static Color text(bool isDark) => isDark ? Colors.white : ink;
  static Color muted(bool isDark) =>
      isDark ? Colors.white.withValues(alpha: 0.75) : inkMuted;
  static Color faint(bool isDark) =>
      isDark ? Colors.white.withValues(alpha: 0.55) : inkFaint;
  static Color surface(bool isDark) => isDark ? paperDark : paper;
}
