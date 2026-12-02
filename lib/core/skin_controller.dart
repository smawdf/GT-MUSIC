// ignore_for_file: prefer_initializing_formals
// 具名参数不能以下划线开头，所以私有字段只能走初始化列表 —— 这条 lint 在这里是误报。
/// 皮肤开关：MeiloX「外观」页里那几项，全部落 SharedPreferences。
///
/// 为什么单独一个控制器而不是塞进 ThemeController：ThemeController 只管
/// system/light/dark，它是 Material 的标准语义；这里的动态主题、强调色、
/// 字间距、液态玻璃都是本皮肤自己的概念，混进去会让「深色模式」
/// 这个词一会儿指系统主题、一会儿指封面取色。
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'liquid_glass.dart';
import 'meilo_accent.dart';
import 'meilo_skin.dart';
import 'meilo_type.dart';
import 'theme_preset.dart';

class SkinController extends ChangeNotifier {
  SkinController({
    bool dynamicTheme = true,
    Color accent = MeiloSkin.accentDefault,
    double letterSpacing = MeiloType.defaultTracking,
    bool glass = true,
    String presetId = kDefaultThemePresetId,
    ThemeStyle themeStyle = ThemeStyle.solid,
    ThemeSource themeSource = ThemeSource.preset,
    CoverMood coverMood = CoverMood.calm,
    PlayerBackground playerBackground = PlayerBackground.cover,
    bool fullBleedCover = false,
    bool animatedArt = true,
    bool liquidSound = false,
    double liquidSoundVolume = defaultLiquidSoundVolume,
    NavBarMaterial navBarMaterial = NavBarMaterial.liquid,
    bool dockAutoCollapse = true,
    bool showDockLabels = true,
  }) : _dynamicTheme = dynamicTheme,
       _accent = accent,
       _accentCustom = accent.toARGB32() != MeiloSkin.accentDefault.toARGB32(),
       _letterSpacing = letterSpacing,
       _glass = glass,
       _presetId = presetId,
       _themeStyle = themeStyle,
       _themeSource = themeSource,
       _coverMood = coverMood,
       _playerBackground = playerBackground,
       _fullBleedCover = fullBleedCover,
       _animatedArt = animatedArt,
       _liquidSound = liquidSound,
       _liquidSoundVolume = liquidSoundVolume.clamp(0.0, 1.0).toDouble(),
       _navBarMaterial = navBarMaterial,
       _dockAutoCollapse = dockAutoCollapse,
       _showDockLabels = showDockLabels;

  // 构造函数**不**写 [kNavBarMaterial]：外观页/单测会随手 new 一个临时
  // SkinController 当兜底（它带着默认的 liquid），那一下会把用户已选的
  // 材质档（比如纯色省电）在全局读口上悄悄改回液态玻璃 —— 而界面里真正
  // 在用的那个 controller 完全没变，底栏却换了材质。
  // 同步只发生在「有真值可读」的入口：[load] / [reload] / [reset] /
  // [setNavBarMaterial]。

  /// 液体切换同步音效默认音量（音效本身默认关闭）。
  static const double defaultLiquidSoundVolume = 0.65;

  static const String _kDynamic = 'skin.dynamic_theme';
  static const String _kPreset = 'skin.theme_preset';
  static const String _kStyle = 'skin.theme_style';
  static const String _kSource = 'skin.theme_source';
  static const String _kCoverMood = 'skin.cover_mood';
  static const String _kPlayerBg = 'player.background';

  /// 播放页 3:4 全出血封面开关。默认关闭，保持既有方形封面布局。
  static const String keyFullBleedCover = 'skin.full_bleed_cover';

  /// 动态封面总开关：关掉后专辑页、歌手页与全屏播放页的封面呼吸/漂移停住。
  /// 默认 true，保持既有动态效果不变。
  static const String animatedArtKey = 'skin.animated_art';
  static const String _kAccent = 'skin.accent';
  static const String _kTracking = 'skin.letter_spacing';
  static const String _kGlass = 'skin.glass';
  static const String _kLiquidSound = 'skin.liquid_sound';
  static const String _kLiquidSoundVolume = 'skin.liquid_sound_volume';

  /// 底栏 / 迷你条的材质档（`NavBarMaterial` 的 id）。
  static const String keyNavBarMaterial = 'skin.nav_bar_material';

  /// 有迷你条时底栏是否随滚动收成一枚圆。默认开（既有行为）。
  static const String keyDockAutoCollapse = 'skin.dock_auto_collapse';

  /// 底栏四格是否显示文字标签。默认开（既有行为）。
  static const String keyShowDockLabels = 'skin.dock_labels';

  bool _dynamicTheme;
  Color _accent;

  /// 用户是否在外观页选过强调色。没选过就吃默认墨色（浅黑/深白），
  /// 选过才走 HCT 对比度修正 —— 见 MeiloAccent.resolve 的注释。
  bool _accentCustom;
  double _letterSpacing;
  bool _glass;

  /// 全局配色主题 id（`skin.theme_preset`）。面颜色由 [preset] 现算。
  String _presetId;

  /// 主题背景风格（`skin.theme_style`）：纯色 / 渐变。
  ThemeStyle _themeStyle;

  /// 主题来源（`skin.theme_source`）：固定配色 / 跟随封面取色。
  ThemeSource _themeSource;

  /// 封面取色观感档（`skin.cover_mood`）：低调 / 鲜艳。
  CoverMood _coverMood;

  /// 播放页背景（`player.background`）：封面取色 / 纯色 / 渐变，与全局主题分开。
  PlayerBackground _playerBackground;

  /// 播放页是否使用 3:4 全出血动态封面（默认关闭）。
  bool _fullBleedCover;

  /// 动态封面总开关（默认开启）。关闭后各封面动画停在静止基准态。
  bool _animatedArt;

  /// 液体主题切换音效开关（`skin.liquid_sound`，默认关闭）。
  bool _liquidSound;

  /// 液体主题切换音效音量（`skin.liquid_sound_volume`，范围 0.0..1.0）。
  double _liquidSoundVolume;

  /// 底栏 / 迷你条的材质档（`skin.nav_bar_material`），默认 [NavBarMaterial.liquid]。
  NavBarMaterial _navBarMaterial;

  /// 有迷你条时底栏是否随滚动收起（`skin.dock_auto_collapse`），默认 true。
  bool _dockAutoCollapse;

  /// 底栏是否显示文字标签（`skin.dock_labels`），默认 true。
  bool _showDockLabels;

  /// 当前全局配色主题。
  ThemePreset get preset => themePresetById(_presetId);

  /// 主题背景风格。
  ThemeStyle get themeStyle => _themeStyle;

  /// 主题来源：固定配色 / 跟随封面取色。
  ThemeSource get themeSource => _themeSource;

  /// 封面取色观感档：低调（柔和彩纸）/ 鲜艳（更贴原色）。
  CoverMood get coverMood => _coverMood;

  /// 播放页背景。
  PlayerBackground get playerBackground => _playerBackground;

  /// 播放页是否启用贴顶满宽的 3:4 全出血呼吸封面。
  bool get fullBleedCover => _fullBleedCover;

  /// 动态封面总开关：false 时停止专辑/歌手/播放页的封面循环动画。
  bool get animatedArt => _animatedArt;

  /// 液体主题切换同步音效是否开启（默认关闭）。
  bool get liquidSound => _liquidSound;

  /// 液体主题切换同步音效音量 `[0.0, 1.0]`。
  double get liquidSoundVolume => _liquidSoundVolume;

  /// 底栏 / 迷你条的材质档：真液态玻璃 / 轻磨砂 / 纯色省电。
  NavBarMaterial get navBarMaterial => _navBarMaterial;

  /// 有迷你条时底栏是否随滚动收成一枚圆。
  bool get dockAutoCollapse => _dockAutoCollapse;

  /// 底栏四格是否显示文字标签。
  bool get showDockLabels => _showDockLabels;

  /// 背景是否跟随当前封面取色（播放页 / 迷你条）。
  bool get dynamicTheme => _dynamicTheme;

  /// 全局强调色（选中态、进度条、FAB 图标底）—— 这里存的是**种子色**，
  /// 也就是用户在外观页选的那个圆点；渲染前要过 [accentFor]。
  Color get accent => _accent;

  /// 种子色按页面亮度校正后的强调色。
  ///
  /// 为什么不在 getter 里直接算：getter 没有 context，算不出深浅；而 MeiloX
  /// 的强调色是跟着 MaterialTheme 走的（`MainActivity.kt:517-523` 浅深两套
  /// 默认值 + `ColorExtractionUtils` 的 HCT 对比度二分）。
  Color accentFor(bool isDark) =>
      MeiloAccent.resolve(_accentCustom ? _accent : null, isDark: isDark);

  /// 界面字间距，**绝对值**（逻辑像素 / sp），不是倍率。
  ///
  /// MeiloX `PreferenceKeys.kt:55-57`：默认 0.7、上限 1.4，
  /// 直接进 `appTypography(letterSpacing)` 的 `TextStyle.letterSpacing`。
  /// 老版本这里存的是倍率（1.0 = 不调），读到 >1.4 的值时按 `× 0.7` 迁移。
  double get letterSpacing => _letterSpacing;

  /// 「折射与色散」子项（总开关关着时无效）：关掉仍是玻璃面，只把透镜与色散收平。
  bool get glass => _glass;

  static Future<SkinController> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final c = SkinController(
        dynamicTheme: sp.getBool(_kDynamic) ?? true,
        accent: Color(
          sp.getInt(_kAccent) ?? MeiloSkin.accentDefault.toARGB32(),
        ),
        letterSpacing: _migrateTracking(sp.getDouble(_kTracking)),
        glass: sp.getBool(_kGlass) ?? true,
        presetId: sp.getString(_kPreset) ?? kDefaultThemePresetId,
        themeStyle: themeStyleFromId(sp.getString(_kStyle)),
        themeSource: themeSourceFromId(sp.getString(_kSource)),
        coverMood: coverMoodFromId(sp.getString(_kCoverMood)),
        playerBackground: playerBackgroundFromId(sp.getString(_kPlayerBg)),
        fullBleedCover: sp.getBool(keyFullBleedCover) ?? false,
        animatedArt: sp.getBool(animatedArtKey) ?? true,
        liquidSound: sp.getBool(_kLiquidSound) ?? false,
        liquidSoundVolume:
            (sp.getDouble(_kLiquidSoundVolume) ?? defaultLiquidSoundVolume)
                .clamp(0.0, 1.0)
                .toDouble(),
        navBarMaterial: NavBarMaterial.fromId(sp.getString(keyNavBarMaterial)),
        dockAutoCollapse: sp.getBool(keyDockAutoCollapse) ?? true,
        showDockLabels: sp.getBool(keyShowDockLabels) ?? true,
      );
      MeiloSkin.activePreset = c.preset;
      MeiloSkin.activeStyle = c.themeStyle;
      kNavBarMaterial = c.navBarMaterial;
      return c;
    } catch (_) {
      return SkinController();
    }
  }

  /// 从磁盘重读五项（恢复备份之后用）。
  ///
  /// 就地更新字段再通知，**不换实例**：页面里的 SkinScope 握着这个对象，
  /// 换一个没人监听的新对象等于什么也没发生。
  Future<void> reload() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final next = SkinController(
        dynamicTheme: sp.getBool(_kDynamic) ?? true,
        accent: Color(
          sp.getInt(_kAccent) ?? MeiloSkin.accentDefault.toARGB32(),
        ),
        letterSpacing: _migrateTracking(sp.getDouble(_kTracking)),
        glass: sp.getBool(_kGlass) ?? true,
        presetId: sp.getString(_kPreset) ?? kDefaultThemePresetId,
        themeStyle: themeStyleFromId(sp.getString(_kStyle)),
        themeSource: themeSourceFromId(sp.getString(_kSource)),
        coverMood: coverMoodFromId(sp.getString(_kCoverMood)),
        playerBackground: playerBackgroundFromId(sp.getString(_kPlayerBg)),
        fullBleedCover: sp.getBool(keyFullBleedCover) ?? false,
        animatedArt: sp.getBool(animatedArtKey) ?? true,
        liquidSound: sp.getBool(_kLiquidSound) ?? false,
        liquidSoundVolume:
            (sp.getDouble(_kLiquidSoundVolume) ?? defaultLiquidSoundVolume)
                .clamp(0.0, 1.0)
                .toDouble(),
        navBarMaterial: NavBarMaterial.fromId(sp.getString(keyNavBarMaterial)),
        dockAutoCollapse: sp.getBool(keyDockAutoCollapse) ?? true,
        showDockLabels: sp.getBool(keyShowDockLabels) ?? true,
      );
      _dynamicTheme = next._dynamicTheme;
      _accent = next._accent;
      _accentCustom = next._accentCustom;
      _letterSpacing = next._letterSpacing;
      _glass = next._glass;
      _presetId = next._presetId;
      _themeStyle = next._themeStyle;
      _themeSource = next._themeSource;
      _coverMood = next._coverMood;
      _playerBackground = next._playerBackground;
      _fullBleedCover = next._fullBleedCover;
      _animatedArt = next._animatedArt;
      _liquidSound = next._liquidSound;
      _liquidSoundVolume = next._liquidSoundVolume;
      _navBarMaterial = next._navBarMaterial;
      _dockAutoCollapse = next._dockAutoCollapse;
      _showDockLabels = next._showDockLabels;
      MeiloSkin.activePreset = next.preset;
      MeiloSkin.activeStyle = next.themeStyle;
      kNavBarMaterial = _navBarMaterial;
      notifyListeners();
    } catch (_) {
      // 读盘失败就维持当前值：备份恢复本身已经报过结果了。
    }
  }

  Future<void> setDynamicTheme(bool v) async {
    if (_dynamicTheme == v) return;
    _dynamicTheme = v;
    notifyListeners();
    await _put((sp) => sp.setBool(_kDynamic, v));
  }

  Future<void> setAccent(Color v) async {
    if (_accent.toARGB32() == v.toARGB32() && _accentCustom) return;
    _accent = v;
    _accentCustom = true;
    notifyListeners();
    await _put((sp) => sp.setInt(_kAccent, v.toARGB32()));
  }

  /// 选中全局配色主题：换纸面色系，并把强调色也同步成该主题的种子色
  /// （之后还能在「强调色」里单独微调）。墨白主题回到默认墨色强调。
  Future<void> setThemePreset(String id) async {
    final preset = themePresetById(id);
    if (_presetId == preset.id) return;
    _presetId = preset.id;
    MeiloSkin.activePreset = preset;
    _accent = preset.seed;
    _accentCustom = !preset.neutral;
    notifyListeners();
    await _put((sp) => sp.setString(_kPreset, preset.id));
    await _put((sp) => sp.setInt(_kAccent, preset.seed.toARGB32()));
  }

  /// 切换主题来源：固定配色 / 跟随封面取色。
  Future<void> setThemeSource(ThemeSource source) async {
    if (_themeSource == source) return;
    _themeSource = source;
    // 封面取色本身就是双色渐变（主色相 + 第二色相），切到它时把风格也置为渐变。
    if (source == ThemeSource.cover) {
      _themeStyle = ThemeStyle.gradient;
      MeiloSkin.activeStyle = ThemeStyle.gradient;
    }
    notifyListeners();
    await _put((sp) => sp.setString(_kSource, themeSourceId(source)));
    if (source == ThemeSource.cover) {
      await _put(
        (sp) => sp.setString(_kStyle, themeStyleId(ThemeStyle.gradient)),
      );
    }
  }

  /// 切换封面取色观感档：低调 / 鲜艳。
  Future<void> setCoverMood(CoverMood mood) async {
    if (_coverMood == mood) return;
    _coverMood = mood;
    notifyListeners();
    await _put((sp) => sp.setString(_kCoverMood, coverMoodId(mood)));
  }

  /// 切换主题背景风格：纯色 / 渐变。
  Future<void> setThemeStyle(ThemeStyle style) async {
    if (_themeStyle == style) return;
    _themeStyle = style;
    MeiloSkin.activeStyle = style;
    notifyListeners();
    await _put((sp) => sp.setString(_kStyle, themeStyleId(style)));
  }

  /// 切换播放页背景：封面取色 / 纯色 / 渐变（与全局主题分开）。
  Future<void> setPlayerBackground(PlayerBackground mode) async {
    if (_playerBackground == mode) return;
    _playerBackground = mode;
    notifyListeners();
    await _put((sp) => sp.setString(_kPlayerBg, playerBackgroundId(mode)));
  }

  Future<void> setLetterSpacing(double v) async {
    final clamped = v.clamp(0.0, MeiloType.maxTracking).toDouble();
    if (_letterSpacing == clamped) return;
    _letterSpacing = clamped;
    notifyListeners();
    await _put((sp) => sp.setDouble(_kTracking, clamped));
  }

  Future<void> setGlass(bool v) async {
    if (_glass == v) return;
    _glass = v;
    notifyListeners();
    await _put((sp) => sp.setBool(_kGlass, v));
  }

  /// 切换播放页 3:4 全出血动态封面（默认关闭，用户选择持久落盘）。
  Future<void> setFullBleedCover(bool v) async {
    if (_fullBleedCover == v) return;
    _fullBleedCover = v;
    notifyListeners();
    await _put((sp) => sp.setBool(keyFullBleedCover, v));
  }

  /// 开关动态封面（默认开启，用户选择持久落盘）。
  Future<void> setAnimatedArt(bool v) async {
    if (_animatedArt == v) return;
    _animatedArt = v;
    notifyListeners();
    await _put((sp) => sp.setBool(animatedArtKey, v));
  }

  /// 开关液体主题切换同步音效（默认关闭，用户选择持久落盘）。
  Future<void> setLiquidSound(bool v) async {
    if (_liquidSound == v) return;
    _liquidSound = v;
    notifyListeners();
    await _put((sp) => sp.setBool(_kLiquidSound, v));
  }

  /// 调节液体主题切换同步音效音量 `[0.0, 1.0]` 并持久落盘。
  Future<void> setLiquidSoundVolume(double v) async {
    final double clamped = v.clamp(0.0, 1.0).toDouble();
    if ((_liquidSoundVolume - clamped).abs() < 0.0001) return;
    _liquidSoundVolume = clamped;
    notifyListeners();
    await _put((sp) => sp.setDouble(_kLiquidSoundVolume, clamped));
  }

  /// 切换底栏 / 迷你条的材质档（液态玻璃 / 轻磨砂 / 纯色省电）。
  ///
  /// 同步把 [kNavBarMaterial] 写上再通知：材质层是**同步读**这个全局量的
  /// （`navGlassShell` 里没有 context 可查），只落盘不同步的话这一帧仍画旧档，
  /// 要等下一次重建才变 —— 表现就是「选了没反应，切个页面才生效」。
  Future<void> setNavBarMaterial(NavBarMaterial v) async {
    final changed = _navBarMaterial != v;
    // 值没变也要落一次盘：恢复备份之后可能只有盘上这一项是旧的，
    // 而这里返回得太早会让「选了但没写」变成一个查不出来的悬案。
    _navBarMaterial = v;
    kNavBarMaterial = v;
    if (changed) notifyListeners();
    await _put((sp) => sp.setString(keyNavBarMaterial, v.id));
  }

  /// 有迷你条时底栏是否随滚动收成一枚圆。
  Future<void> setDockAutoCollapse(bool v) async {
    if (_dockAutoCollapse == v) return;
    _dockAutoCollapse = v;
    notifyListeners();
    await _put((sp) => sp.setBool(keyDockAutoCollapse, v));
  }

  /// 底栏四格是否显示文字标签。
  Future<void> setShowDockLabels(bool v) async {
    if (_showDockLabels == v) return;
    _showDockLabels = v;
    notifyListeners();
    await _put((sp) => sp.setBool(keyShowDockLabels, v));
  }

  Future<void> reset() async {
    _dynamicTheme = true;
    _accent = MeiloSkin.accentDefault;
    _accentCustom = false;
    _letterSpacing = MeiloType.defaultTracking;
    _glass = true;
    _presetId = kDefaultThemePresetId;
    _themeStyle = ThemeStyle.solid;
    _themeSource = ThemeSource.preset;
    _coverMood = CoverMood.calm;
    _playerBackground = PlayerBackground.cover;
    _fullBleedCover = false;
    _animatedArt = true;
    _liquidSound = false;
    _liquidSoundVolume = defaultLiquidSoundVolume;
    _navBarMaterial = NavBarMaterial.liquid;
    _dockAutoCollapse = true;
    _showDockLabels = true;
    MeiloSkin.activePreset = themePresetById(_presetId);
    MeiloSkin.activeStyle = _themeStyle;
    kNavBarMaterial = _navBarMaterial;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.remove(_kDynamic);
      await sp.remove(_kAccent);
      await sp.remove(_kTracking);
      await sp.remove(_kGlass);
      await sp.remove(_kPreset);
      await sp.remove(_kStyle);
      await sp.remove(_kSource);
      await sp.remove(_kCoverMood);
      await sp.remove(_kPlayerBg);
      await sp.remove(keyFullBleedCover);
      await sp.remove(animatedArtKey);
      await sp.remove(_kLiquidSound);
      await sp.remove(_kLiquidSoundVolume);
      await sp.remove(keyNavBarMaterial);
      await sp.remove(keyDockAutoCollapse);
      await sp.remove(keyShowDockLabels);
    } catch (_) {}
  }

  /// 旧值（倍率 1.0）迁移成绝对值（0.7）。只认一次：> 上限的就是老口径。
  static double _migrateTracking(double? raw) {
    if (raw == null) return MeiloType.defaultTracking;
    if (raw > MeiloType.maxTracking) {
      return MeiloType.trackingFromRatio(raw)
          .clamp(0.0, MeiloType.maxTracking)
          .toDouble();
    }
    return raw;
  }

  Future<void> _put(Future<bool> Function(SharedPreferences sp) op) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await op(sp);
    } catch (_) {}
  }
}

/// 皮肤作用域：让每个页面都能 `SkinScope.of(context)` 拿到开关，
/// 不必把 SkinController 一层层透传（主壳已经有 20 多个构造参数了）。
class SkinScope extends InheritedNotifier<SkinController> {
  const SkinScope({
    super.key,
    required SkinController controller,
    required super.child,
  }) : super(notifier: controller);

  static SkinController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<SkinScope>();
    assert(scope != null, 'SkinScope 缺失：页面必须在 SkinScope 之下');
    return scope!.notifier!;
  }

  static SkinController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SkinScope>()?.notifier;
}
