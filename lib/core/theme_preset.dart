import 'package:flutter/material.dart';

/// 当前播放封面的种子色（全局「封面取色」主题用它）。Shell 换封面时更新。
///
/// 直接写仍会通知自己的监听者（现有测试/调用方依赖这一点），同时转发一次
/// [kCoverSeedChanges]。成对更新请用 [setCoverSeeds]，它只广播一次合并通知。
final ValueNotifier<Color?> kCoverSeed = ValueNotifier<Color?>(null);

/// 当前播放封面的第二色相种子（双色渐变用）。与 [kCoverSeed] 同步订阅，
/// 避免第二色相异步到达时全局背景漏刷。
final ValueNotifier<Color?> kCoverSeed2 = ValueNotifier<Color?>(null);

class _CoverSeedNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

final _CoverSeedNotifier _coverSeedChanges = _CoverSeedNotifier();

void _onDirectCoverSeedChange() {
  if (!_batchingCoverSeeds) _coverSeedChanges.notify();
}

/// 合并后的封面种子变化信号。成对更新时最多通知一次；固定配色主题不订阅它。
Listenable get kCoverSeedChanges {
  // 首次访问时才挂转发：Dart 顶层惰性初始化保证 notifier 与回调都已就位。
  _seedForwardingSetup ??= () {
    kCoverSeed.addListener(_onDirectCoverSeedChange);
    kCoverSeed2.addListener(_onDirectCoverSeedChange);
    return true;
  }();
  return _coverSeedChanges;
}

bool? _seedForwardingSetup;

bool _batchingCoverSeeds = false;

/// 原子更新两个封面种子：任一值真的变化才广播，且整个批次只广播一次。
void setCoverSeeds(
  Color? primary, {
  Color? secondary,
  bool updateSecondary = true,
}) {
  final bool primaryChanged = kCoverSeed.value != primary;
  final bool secondaryChanged =
      updateSecondary && kCoverSeed2.value != secondary;
  if (!primaryChanged && !secondaryChanged) return;
  _batchingCoverSeeds = true;
  try {
    if (secondaryChanged) kCoverSeed2.value = secondary;
    if (primaryChanged) kCoverSeed.value = primary;
  } finally {
    _batchingCoverSeeds = false;
  }
  _coverSeedChanges.notify();
}

/// 一套全局配色主题：只存「种子色 + 名字」，具体面颜色由
/// [MeiloSkin.surfacesOf] 按种子色的色相现算（低彩度、按亮度分深浅）。
///
/// 为什么不是给每个主题手写十几组色值：主题越多，手写的色值越容易在某一块
/// 落单（浅色页底对了、卡片却是另一个色相），最后同屏两种纸面。算法派生
/// 保证同一主题下页底 / 卡片 / 发丝线始终同源，加减主题也只改一行种子色。
class ThemePreset {
  const ThemePreset({
    required this.id,
    required this.name,
    required this.seed,
    this.seed2,
    this.neutral = false,
  });

  /// 持久化用的稳定 id，不随显示名变。
  final String id;

  /// 外观页显示的中文名。
  final String name;

  /// 主题种子色：派面色相、并作为该主题的默认强调色。
  final Color seed;

  /// 第二色相（仅「封面取色」用）：让主题背景做成双色渐变，而不是单色。
  final Color? seed2;

  /// 是否「墨白」中性主题 —— true 时面颜色完全走 MeiloX 原值，不带任何色相。
  final bool neutral;
}

/// 主题来源：固定配色（8 套预设）或跟随当前封面取色。只影响全局主题。
enum ThemeSource { preset, cover }

String themeSourceLabel(ThemeSource s) => switch (s) {
  ThemeSource.preset => '固定配色',
  ThemeSource.cover => '封面取色',
};

ThemeSource themeSourceFromId(String? id) =>
    id == 'cover' ? ThemeSource.cover : ThemeSource.preset;
String themeSourceId(ThemeSource s) =>
    s == ThemeSource.cover ? 'cover' : 'preset';

/// 「封面取色」的观感档：低调 = 柔和的彩纸；鲜艳 = 更贴封面原色。
enum CoverMood { calm, vivid }

String coverMoodLabel(CoverMood m) => switch (m) {
  CoverMood.calm => '低调',
  CoverMood.vivid => '鲜艳',
};

CoverMood coverMoodFromId(String? id) =>
    id == 'vivid' ? CoverMood.vivid : CoverMood.calm;
String coverMoodId(CoverMood m) => m == CoverMood.vivid ? 'vivid' : 'calm';

/// 主题背景风格：纯色 / 渐变。只影响全局背景层，不影响播放页。
enum ThemeStyle { solid, gradient }

String themeStyleLabel(ThemeStyle s) => switch (s) {
  ThemeStyle.solid => '纯色',
  ThemeStyle.gradient => '渐变',
};

/// 播放页背景：封面动态流体（默认）/ 封面渐变（省电）/ 深色纯色 / 深色渐变。
/// 与全局主题分开。
enum PlayerBackground { cover, coverGradient, solid, gradient }

/// 播放页背景的显示名。刻意不与全局主题的「封面取色」重名 —— 两者是两套
/// 完全独立的设置，名字撞在一起用户会以为改一个另一个也跟着变。
String playerBackgroundLabel(PlayerBackground p) => switch (p) {
  PlayerBackground.cover => '封面动态流体',
  PlayerBackground.coverGradient => '封面渐变（省电）',
  PlayerBackground.solid => '深色纯色',
  PlayerBackground.gradient => '深色渐变',
};

ThemeStyle themeStyleFromId(String? id) =>
    id == 'gradient' ? ThemeStyle.gradient : ThemeStyle.solid;
String themeStyleId(ThemeStyle s) =>
    s == ThemeStyle.gradient ? 'gradient' : 'solid';

PlayerBackground playerBackgroundFromId(String? id) => switch (id) {
  'coverGradient' => PlayerBackground.coverGradient,
  'solid' => PlayerBackground.solid,
  'gradient' => PlayerBackground.gradient,
  _ => PlayerBackground.cover,
};
String playerBackgroundId(PlayerBackground p) => switch (p) {
  PlayerBackground.cover => 'cover',
  PlayerBackground.coverGradient => 'coverGradient',
  PlayerBackground.solid => 'solid',
  PlayerBackground.gradient => 'gradient',
};

/// 默认主题 id（墨白）。
const String kDefaultThemePresetId = 'ink';

/// 配色主题候选。第一个是默认墨白，其余按冷暖顺序给一圈「带色纸面」。
const List<ThemePreset> kThemePresets = <ThemePreset>[
  ThemePreset(id: 'ink', name: '墨白', seed: Color(0xFF000000), neutral: true),
  ThemePreset(id: 'ocean', name: '海蓝', seed: Color(0xFF0A84FF)),
  ThemePreset(id: 'cyan', name: '青碧', seed: Color(0xFF00C7BE)),
  ThemePreset(id: 'forest', name: '森绿', seed: Color(0xFF30D158)),
  ThemePreset(id: 'sand', name: '暖沙', seed: Color(0xFFC08552)),
  ThemePreset(id: 'sunset', name: '暮橙', seed: Color(0xFFFF9F0A)),
  ThemePreset(id: 'sakura', name: '樱粉', seed: Color(0xFFFF375F)),
  ThemePreset(id: 'violet', name: '紫罗兰', seed: Color(0xFFBF5AF2)),
];

/// 由封面种子色临时拼一个主题：全局主题选「封面取色」时用它。
/// id 带种子色，MeiloSkin 的面颜色缓存就会在换封面（种子变）时自动重算。
ThemePreset coverPreset(Color seed, {Color? seed2}) => ThemePreset(
  id: 'cover-${seed.toARGB32()}-${seed2?.toARGB32() ?? 0}',
  name: '封面取色',
  seed: seed,
  seed2: seed2,
);

/// 按 id 取主题；找不到就退回默认墨白（旧备份里没有这个字段时也走这里）。
ThemePreset themePresetById(String? id) {
  for (final p in kThemePresets) {
    if (p.id == id) return p;
  }
  return kThemePresets.first;
}
