/// MeiloX 皮肤层 —— 液态玻璃那一套的**唯一数值来源**。
///
/// 取值原则改了：以前是「实机截图逐项量」，现在是**照抄源码**。
/// 出处逐个标在常数上方，路径相对 MeiloX 仓库根
/// （本地镜像 `D:/kaifa/apks/meilox_src/src/`，Glasmio 在 `gla/`）：
///
/// - 颜色：`app/src/main/java/com/ljyh/mei/ui/theme/Theme.kt`（dark/light scheme）
///   与 `gla/glasmio-core/.../GlassTokens.kt`（`defaultGlassColors`）
/// - 字号：`ui/theme/Type.kt` 的 `appTypography`，见 core/meilo_type.dart
/// - 尺寸：`GlassTokens.kt` 的 `GlassDimensions` / `GlasmioSpacing`、
///   `ui/theme/Theme.kt` 的 `AppShapes`、`GlassBottomBar.kt` 的底栏常量
///
/// 纪律没变：玻璃只出现在**少数**固定元素上（悬浮底栏、迷你播放条、播放页那两颗
/// 44dp 圆按钮、顶栏的渐进模糊），大面积内容区一律不透明 —— 见 docs/ui-design.md。
library;

import 'package:flutter/material.dart';
import 'package:material_color_utilities/hct/hct.dart';

import 'dock_tint.dart';
import 'meilo_accent.dart';
import 'theme_preset.dart';

/// 一套全局配色的「面」颜色：页底 / 纯白页 / 卡片 / 更高一档 / 占位 / 发丝线。
///
/// 由 [MeiloSkin.surfacesOf] 依据当前 [ThemePreset] 现算。文字色不在这里 ——
/// 正文恒为墨黑 / 纯白，保证任何底色上对比度都够。
class SurfacePalette {
  const SurfacePalette({
    required this.page,
    required this.plain,
    required this.card,
    required this.elevated,
    required this.placeholder,
    required this.hairline,
  });

  final Color page;
  final Color plain;
  final Color card;
  final Color elevated;
  final Color placeholder;
  final Color hairline;
}

/// 语义色 + 尺寸 + 字号的集中定义。
class MeiloSkin {
  const MeiloSkin._();

  /// 当前全局配色主题。由 [SkinController] 在选中 / 载入 / 重置时写入，
  /// 页面读色时现读。默认「墨白」= 与 MeiloX 完全一致的纯中性面。
  static ThemePreset activePreset = kThemePresets.first;

  /// 「封面取色」主题的第二色相（双色渐变用）。转发至响应式 [kCoverSeed2]，
  /// 写入时自动通知全局背景与主壳重建。
  static Color? get activeCoverSeed2 => kCoverSeed2.value;
  static set activeCoverSeed2(Color? value) => kCoverSeed2.value = value;

  /// 当前主题背景风格（纯色 / 渐变）。只作用于全局背景层。
  static ThemeStyle activeStyle = ThemeStyle.solid;

  /// 封面取色是否走「鲜艳」档：只抬高由封面种子派生的面/渐变彩度上限，
  /// 不影响固定预设主题。Shell 按 SkinController.coverMood 现写。
  static bool vividCover = false;

  // ── 颜色 ────────────────────────────────────────────────────────────────
  /// 页底。Theme.kt light `background/surfaceVariant = 0xFFF2F2F7`；
  /// dark `background/surface = Color.Black`（**纯黑**，MeiloX 深色模式确实纯黑）。
  static const Color _pageLight = Color(0xFFF2F2F7);
  static const Color _pageDark = Color(0xFF000000);

  /// 卡片底。light `surface = white`；dark `surfaceVariant = 0xFF1C1C1E`。
  static const Color _cardLight = Color(0xFFFFFFFF);
  static const Color _cardDark = Color(0xFF1C1C1E);

  /// 再高一档的卡（弹出层 / 选中的行）。dark `surfaceBright = 0xFF2C2C2E`。
  static const Color _elevatedDark = Color(0xFF2C2C2E);

  /// 播放页那块沉浸舞台的底色：**恒为纯黑**，不跟全局配色主题走。
  /// 播放页的颜色来自封面取色（[_CoverBackdrop] / MeshFlowBackdrop），
  /// 用户要求「播放页不动」，所以这里单独留一个不经过 [activePreset] 的常量。
  static const Color playerStage = _pageDark;

  /// 默认强调色 = 主题墨色（浅 0xFF000000 / 深 0xFFFFFFFF）。
  ///
  /// 上游 MeiloX `MainActivity.kt:517-523` 用的是系统红（浅 0xFFFF3B30 / 深
  /// 0xFFFF4245）；本项目 2026-11-03 把默认改成墨色 —— 开关轨道、进度条、选中
  /// 标签这些「图标 + 文案」跟着正文墨色走，深浅主题各自自洽。红色只留破坏性
  /// 语义（[destructive]）与「外观 → 强调色」里的「玫红」候选。
  static const Color accentDefault = MeiloAccent.lightSeed;

  /// 深色模式的默认强调色（同上：纯白）。
  static const Color accentDark = MeiloAccent.darkSeed;

  // ── Apple Music 品牌绯红 ─────────────────────────────────────────────────
  /// Apple Music 标志性的浅色模式绯红（收藏动作条、音乐库品牌入口）。
  static const Color appleMusicRedLight = Color(0xFFFA243C);

  /// Apple Music 标志性的深色模式绯红（比浅色档略提亮）。
  static const Color appleMusicRedDark = Color(0xFFFA2D48);

  static Color appleMusicRed(bool isDark) =>
      isDark ? appleMusicRedDark : appleMusicRedLight;

  /// 音乐位置的品牌强调色。
  ///
  /// 传入用户当前选中的强调色种子（[SkinController.accent]）：彩色时尊重用户的
  /// 选色（经 [MeiloAccent.resolve] 校正），默认黑白墨色时回落到 Apple Music
  /// 绯红 —— 音乐库入口不会再是一片黑白，外观页的默认语义也没有被改掉。
  static Color musicBrandAccent(BuildContext context, {Color? override}) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final Color? seed = override;
    if (seed != null) {
      final int argb = seed.toARGB32();
      if (argb != accentDefault.toARGB32() &&
          argb != accentDark.toARGB32()) {
        return MeiloAccent.resolve(seed, isDark: dark);
      }
    }
    return appleMusicRed(dark);
  }

  /// 给某个主题 + 亮度算出整套面颜色。
  ///
  /// 「墨白」（neutral）原样返回 MeiloX 的那几个常量，逐字节不变 —— 默认观感
  /// 与之前一模一样。其余主题用主题种子色的**色相**，只调低彩度、抬高/压低
  /// 亮度，得到一层带色相的纸面：浅色是极浅的彩纸，深色是极暗的彩黑，正文
  /// 黑白字压上去仍然安全。强调色 / 文字色不在这里派生。
  static SurfacePalette surfacesOf(ThemePreset preset, bool dark) {
    if (preset.neutral) {
      return dark
          ? const SurfacePalette(
              page: _pageDark,
              plain: Color(0xFF000000),
              card: _cardDark,
              elevated: _elevatedDark,
              placeholder: _elevatedDark,
              hairline: Color(0x2BFFFFFF),
            )
          : const SurfacePalette(
              page: _pageLight,
              plain: Color(0xFFFFFFFF),
              card: _cardLight,
              elevated: _cardLight,
              placeholder: Color(0xFFE5E5EA),
              hairline: Color(0xFFE6E6E6),
            );
    }
    final seedHct = Hct.fromInt(preset.seed.toARGB32());
    final double hue = seedHct.hue;
    // 灰阶种子（chroma < 4）没有稳定色相，别硬染成别的颜色 —— 收成近中性，
    // 否则「石墨」会被调成跟「海蓝」一样的蓝。彩色种子的彩度按比例压到
    // 纸面能承受的范围，保证浅色仍是「彩纸」而不是荧光块。
    final double tint = seedHct.chroma < 4
        ? 2.5
        : (seedHct.chroma * (vividCover ? 1.0 : 0.6))
              .clamp(8.0, vividCover ? 72.0 : 40.0)
              .toDouble();
    Color t(double tone, double chroma) =>
        Color(Hct.from(hue, chroma, tone).toInt());
    if (dark) {
      // 深色底不再压死在 tone 6（sRGB 在 tone 6 几乎放不下任何彩度，所有封面
      // 都会塌成近纯黑）：抬到 8 / 10.5 透出专辑氛围色，卡片与抬升面阶梯拉开，
      // 白字压上去对比度仍稳超 12:1。
      return SurfacePalette(
        page: t(vividCover ? 10.5 : 8.0, tint * (vividCover ? 0.95 : 0.85)),
        plain: t(vividCover ? 8.0 : 6.0, tint * (vividCover ? 0.95 : 0.9)),
        card: t(vividCover ? 17.5 : 14.5, tint),
        elevated: t(vividCover ? 24.0 : 20.5, tint),
        placeholder: t(vividCover ? 24.0 : 20.5, tint * (vividCover ? 0.75 : 0.7)),
        hairline: const Color(0x2BFFFFFF),
      );
    }
    // 浅色底避开 tone 96 的 sRGB 色域天花板（之前 calm 与 vivid 在 96 附近
    // 都被切回近白灰，肉眼几乎看不出封面染色）：画布下沉到 94.5 / 90.5 释放
    // 彩度，卡片反而抬亮到 98.2 / 97.2 像清透白卡浮在彩色纸面上，层次更高级，
    // 黑字对比度仍 ≥ 13:1。
    return SurfacePalette(
      page: t(vividCover ? 90.5 : 94.5, tint * (vividCover ? 0.90 : 0.65)),
      plain: t(vividCover ? 95.0 : 97.5, tint * (vividCover ? 0.68 : 0.50)),
      card: t(vividCover ? 97.2 : 98.2, tint * (vividCover ? 0.58 : 0.42)),
      elevated: t(vividCover ? 94.2 : 96.2, tint * (vividCover ? 0.82 : 0.65)),
      placeholder: t(vividCover ? 85.5 : 89.5, tint * (vividCover ? 0.85 : 0.70)),
      hairline: t(vividCover ? 81.5 : 85.5, tint * (vividCover ? 0.75 : 0.60)),
    );
  }

  // 面颜色每帧被大量调用（页底 / 卡片 / 发丝线），HCT 换算不便宜 ——
  // 按主题 id 缓存深浅两套，主题一换（id 变）才重算。
  static String? _cacheId;
  static SurfacePalette? _cacheLight;
  static SurfacePalette? _cacheDark;

  static SurfacePalette _surfaces(bool dark) {
    final preset = activePreset;
    // 缓存键带上「低调/鲜艳」：切档时面颜色要重算，否则沿用旧彩度。
    // 只拼种子的 ARGB，不拼 preset.id：封面预设的 id 里还含第二色相，而
    // surfacesOf 根本不读 seed2 —— 拼 id 等于每换一次第二色相白算两套 HCT。
    final key =
        '${preset.seed.toARGB32()}|${preset.neutral}|${vividCover ? 'v' : 'c'}';
    if (_cacheId != key) {
      _cacheId = key;
      _cacheLight = surfacesOf(preset, false);
      _cacheDark = surfacesOf(preset, true);
    }
    return dark ? _cacheDark! : _cacheLight!;
  }

  /// 按指定封面种子色算出「抬升面」底色，与 [surfacesOf] 共用同一套 HCT 派生
  /// 公式（包括 `chroma < 4` 的灰阶回落），但不读 [activePreset]、不写缓存。
  /// 用于详情页弹层在全局主题之外保留当前封面的色彩身份，避免串色。
  static Color elevatedForSeed(Color seed, bool dark) {
    final hct = Hct.fromInt(seed.toARGB32());
    final double tint = hct.chroma < 4
        ? 2.5
        : (hct.chroma * (vividCover ? 1.0 : 0.6))
              .clamp(8.0, vividCover ? 72.0 : 40.0)
              .toDouble();
    final double tone = dark
        ? (vividCover ? 24.0 : 20.5)
        : (vividCover ? 94.2 : 96.2);
    return Color(Hct.from(hct.hue, tint, tone).toInt());
  }

  static Color page(bool dark) => _surfaces(dark).page;

  /// 首页与发现页的页底。
  ///
  /// 2026-11 起与 [page] **同源**：以前中性主题给的是纯白 `#FFFFFF`，而音乐库 /
  /// 设置页走的是 `#F2F2F7`，四个主 Tab 之间切换会看到一条明显的底色跳变；
  /// 带色主题下 plain 又是另一档 tone（深色 tone 4 vs page tone 6），跳变更脏。
  /// 统一取 [page] 之后，画布只有一个来源，首页 / 发现 / 书库 / 设置完全一致。
  static Color plainPage(bool dark) => page(dark);
  static Color card(bool dark) => _surfaces(dark).card;
  static Color elevated(bool dark) => _surfaces(dark).elevated;

  /// 三级文字，全部来自 Theme.kt 的 `onSurface` / `onSurfaceVariant`：
  /// content = 黑 / 白；secondary = 0x993C3C43 / 0xB2EBEBF5；
  /// tertiary = 0x4D3C3C43 / 0x4DEBEBF5。
  static Color text(bool dark) => dark ? Colors.white : Colors.black;
  static Color sub(bool dark) =>
      dark ? const Color(0xB2EBEBF5) : const Color(0x993C3C43);
  static Color faint(bool dark) =>
      dark ? const Color(0x4DEBEBF5) : const Color(0x4D3C3C43);

  /// 分隔线。dark `outlineVariant = 0x2BFFFFFF` / light `0xFFE6E6E6`；
  /// 带色主题下浅色发丝线取同色相的低亮度一档。
  static Color hairline(bool dark) => _surfaces(dark).hairline;

  /// 危险色。dark `error = 0xFFFF4245` / light `0xFFFF383C`。
  static Color destructive(bool dark) =>
      dark ? const Color(0xFFFF4245) : const Color(0xFFFF383C);

  /// 分段控件轨道底。中性主题沿用 GlassTokens 的原值；带色主题下改用主题种子色
  /// 的低透明度，控件区也能看出主题色（不再永远一块灰）。
  static Color segmentTrack(bool dark) {
    final preset = activePreset;
    if (preset.neutral) {
      return dark
          ? Colors.white.withValues(alpha: 0.12)
          : const Color(0x1F767680);
    }
    return preset.seed.withValues(alpha: dark ? 0.22 : 0.14);
  }

  /// 底栏「选中块」的底色：**半透白、中性**（浅 30% / 深 22%，见
  /// `core/dock_tint.dart`）。
  ///
  /// 恒为中性：歌曲色只落在图标的 tint 与 label 的 colorFilter 上（MeiloX
  /// `indicatorBaseColor` 原样思路，只是 α 从 0.10 抬到 0.30 / 0.22，色相
  /// 从「浅黑 / 深白」统一成白）。这里曾经跟着主题种子/封面色染色，结果
  /// 「选中的是整个块」而不是「选中的图标与文字」—— 这一层颜色不该存在。
  static Color dockIndicator(bool dark) => dockIndicatorColor(dark);

  /// 封面色参与时的底栏选中块。**保持中性**，[accent] 只作签名兼容保留 ——
  /// 选中态的颜色由调用方给图标 / 文字（`selectedIconColor` /
  /// `selectedLabelStyle`），不再回流到指示块。
  static Color dockIndicatorTinted(Color accent, {required bool dark}) =>
      dockIndicator(dark);

  /// 分段控件里那块选中底色。
  ///
  /// 不能拿 [elevated]（深色 #2C2C2E）：轨道是 12% 白压在墨底上 ≈ #2A2C2F，
  /// 两块差 2/255，实机上选中块看着根本没动。iOS 自己用的是 #636366。
  static Color segmentThumb(bool dark) =>
      dark ? const Color(0xFF636366) : Colors.white;

  /// 卡片 / 药丸 / 图标片的填充。light surface = white，
  /// dark surfaceVariant = 0xFF1C1C1E —— 与卡片**同色**。
  ///
  /// MeiloX 的药丸（chip）就是一张 elevatedBackground 小卡，不是另开一套纸色；
  /// 全站只有这一种块底色，页面才不会被切成两种材质。
  static Color fill(bool dark) => card(dark);

  /// 卡片 / 药丸 / 行分隔的 1dp 发丝边：light 0xFFE6E6E6 / dark 0x2BFFFFFF。
  static Color stroke(bool dark) => hairline(dark);

  /// 封面占位底（图还没下来时）。light 比页底深一档，空位看得出是位置；
  /// dark 用 elevated 一档（surfaceBright）。带色主题下随主题同色相。
  static Color placeholder(bool dark) => _surfaces(dark).placeholder;

  /// 底部抽屉底衬的渐变。顶浅底深压出体积，**色值从当前主题派生**：
  /// 以前写死 `#1C1C1E → #0A0A0A` / `白 → #F2F2F7`，换成带色主题后弹窗
  /// 底部还是那块中性灰，与页面纸面不是同一套色板。
  static List<Color> sheetGradient(bool dark) {
    final s = _surfaces(dark);
    return <Color>[s.card, s.page];
  }

  /// 不透明 Toast 的底色/字色：浅色用墨卡反白，深色用 elevated 卡留白字。
  static Color toastFill(bool dark) =>
      dark ? _elevatedDark : const Color(0xFF1C1C1E);
  static Color toastInk(bool dark) => Colors.white;

  /// 弹出层的分组列表底透明度（`SheetGroupedListBackgroundAlpha = 0.55f`）——
  /// 为了透出封面渐变，不是玻璃。
  static const double sheetListAlpha = 0.55;

  /// 强调色：有封面色就按 `ColorExtractionUtils` 校正对比度，没有就用当前
  /// 亮度的默认色。调用点不必自己判断深浅，源码也是在这一层掐死。
  static Color accent(BuildContext context, Color? coverAccent) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    return MeiloAccent.resolve(coverAccent, isDark: dark);
  }

  /// 底表（简介 / 选集 / 定时 / 更多 / 歌曲信息）该用深色还是浅色：
  /// **跟应用主题走**，不跟播放页的沉浸式深色走。
  ///
  /// 播放页本身恒为深色底 + 白字（封面取色场，见 `play.dart` 的 `const dark =
  /// true`），但底表是「读」的地方：浅色主题下弹出一块黑底表，跟设置页、
  /// 搜索页的白底完全不是一套。表内文字自己也是按 `iosIsDark(context)` 取的，
  /// 所以底衬必须同源，否则就是黑字压黑底。
  static bool sheetDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  // ── 圆角（Theme.kt `AppShapes = GlasmioShapes(2 / 4 / 8 / 16 / 32)`）────────
  /// 大封面（播放页）。播放页封面走 AppShapes.large 16dp；
  /// 详情页头图是 14dp（PlaylistHeader.kt:153-318），这里取 16。
  static const double radiusCover = 16;

  /// Hero / 杂志大卡。16dp（AppShapes.large）。
  static const double radiusHero = 16;

  /// 横滑小卡封面。10dp（LibraryGridItem 圆角 10）—— 不再是 18。
  static const double radiusCard = 10;

  /// 列表行里的方封面。9dp（LibraryMediaRow）/ 8dp（DetailTrackRow）。
  static const double radiusRowCover = 9;

  /// 底部悬浮胶囊的圆角：**正圆**（stadium），不再照抄 26dp。
  ///
  /// 2026-11-23 YG：「导航栏和播放条的圆角都改为正圆」。Glasmio 的
  /// `regularCornerRadius = 26.dp` 在 60 高的面上上下各留 4dp 直边，读起来仍是
  /// 一块圆角矩形。这里改用库的胶囊哨兵（`GlassDefaults.capsuleRadius = 9999`）：
  /// `GlassTabBar` 在 `barBorderRadius >= capsuleRadius` 时把半径原样喂给 shader
  /// 的 SDF，静止与果冻撑开（画布高过 barHeight）两种状态都恒为正圆 ——
  /// 若写死半高 30，只有静止时是圆，bloom 途中会退回圆角盒子。
  /// 播放条那一端不读这个值：`_MiniStrip` 自己按 `height / 2` 夹出整圆。
  static const double radiusDock = 9999;

  /// 弹出 sheet：`sheetCornerRadius = 38.dp`。
  static const double radiusSheet = 38;

  /// 圆按钮 / chips 一律全圆。
  static const double radiusPill = 999;

  // ── 间距（`GlasmioSpacing(compact 8, regular 16, section 32)`、
  //          `IosPageHorizontalPadding = 16.dp`）────────────────────────────
  /// 页面左右边距。
  static const double pagePad = 16;

  /// 板块之间的竖向间距。
  static const double gapSection = 32;
  static const double gapCard = 16;
  static const double gapTight = 8;

  /// 控件高度 / 图标按钮直径（`controlHeight 48` / `iconButtonSize 44`）。
  static const double controlHeight = 48;
  static const double iconButton = 44;

  // ── 字号（对齐 Type.kt，详见 core/meilo_type.dart）──────────────────────
  /// 34 · 页面大标题（headlineLarge 34/41 Bold）。
  static const double display = 34;

  /// 22 · Hero 卡主标题（headlineSmall 22/28 Bold）。
  static const double hero = 22;

  /// 20 · 板块标题（titleLarge 20/25 SemiBold）。
  static const double section = 20;

  /// 17 · 播放页书名 / 卡片大标题（titleMedium 17/22 SemiBold）。
  static const double title = 17;

  /// 15 · 卡片标题、歌手名（titleSmall 15/20 SemiBold）。
  static const double cardTitle = 15;

  /// 15 · 正文（bodyMedium 15/20 Normal）—— 原来是 14，源码是 15。
  static const double body = 15;

  /// 13 · 说明、「更多」（bodySmall 13/18 Normal）。
  static const double label = 13;

  /// 10 · 角标、时间（labelSmall 10/12 Medium）—— 原来是 11，源码是 10。
  static const double micro = 10;

  // ── 悬浮胶囊底栏（`GlassBottomBar.kt` + `GlassDimensions`）────────────────
  /// 玻璃面高度：`NavigationBarSurfaceHeight = 60.dp`（原来量成 56）。
  ///
  /// 这是**展开态**的高度；合并态整条会收到 `dockMiniHeight`（50），
  /// 见 `lib/ui/meilo_dock.dart` 里按 morph 插值的 `dockHeight`。
  static const double dockHeight = 60;

  /// 悬在底栏上方那条迷你播放条的高度：比导航栏矮一档。
  ///
  /// 2026-11-19 YG：「播放条太高了，确定和底部导航的一样高吗」。实测两者都是
  /// 60，问题不在数值而在轮廓 —— 60 高的播放条两端是全胶囊（圆角 = 高/2）、
  /// 里面塞着封面加两行字，和导航栏同一行时读起来像第二根导航栏。
  /// 压到 56：合并成一行时它居中在两颗 60 的圆之间，视觉上退后半步。
  ///
  /// 2026-11-23 YG：「现在是 56，改成 50 看一下」。50 = 60 的 5/6。
  ///
  /// 同日第二句：「合并也变成 50 吧，就是导航栏缩小成和播放条一样高的」——
  /// 于是这个值不再只是播放条的高度，也成了合并态整条导航栏的目标高度
  /// （`kDockCompactDiameter` 直接引用它）：展开 60 / 合并 50。
  static const double dockMiniHeight = 50;

  /// 底栏整体高度（含 label 时的 `bottomBarHeight = 64.dp`）。
  static const double dockBarHeight = 64;

  /// 底距：系统手势条 inset + 8 + extra(默认 8)（MeloXNavigation:620-633）。
  /// 这里取 16，手势条 inset 由调用点自己加。
  static const double dockBottom = 16;

  /// 整行水平内距：MeloXNavigation:1414-1451 是 20.dp（不是 24）。
  static const double dockSide = 20;

  /// 与胶囊同排的搜索圆钮直径：60.dp（同上，与底栏同一行、右对齐）。
  static const double dockFab = 60;

  /// 未开「液态玻璃」时的毛玻璃参数：白/黑 0.72 + 24px 高斯。
  static const double dockBlur = 24;

  // 迷你播放条：MeiloX MiniPlayer.kt:175-197 的 44dp 胶囊 /
  // 封面 28dp 圆角 5 / 播放键命中 40 图标 22（暂停 18、播放 16）/ 下一首 26。
  static const double miniHeight = 44;
  static const double miniCover = 28;
  static const double miniCoverRadius = 5;
  static const double miniHit = 40;
  static const double miniPlayIcon = 22;
  static const double miniNextIcon = 26;

  /// 深色下给到 0.62：胶囊压在内容上，底下滚过一张亮封面时 0.52 的黑会透成
  /// 浅灰带，白色图标直接糊掉。
  static double dockAlpha(bool dark) => dark ? 0.62 : 0.72;

  /// 胶囊描边。Glasmio `subtleStroke`：dark 0x2BFFFFFF / light 白@0.64。
  static Color dockStroke(bool dark) =>
      dark ? const Color(0x2BFFFFFF) : Colors.white.withValues(alpha: 0.64);

  /// 底栏图标尺寸。展开态源码是 `ExpandedNavigationIconSize = 28.dp`
  /// （`GlassBottomBar.kt:115`），不是圆形模式那个 `CompactBottomControlIconSize 22`
  /// （`:110`，收起成圆钮时才用）。28 也是 `navigationTabGeometry` 里
  /// `protectedIconRadius = 28/2 + 4` 的来源，两处必须同一个数。
  static const double dockIcon = 28;

  /// label：labelSmall 10dp。
  static const double dockLabel = 10;

  // ── 圆形搜索 FAB ─────────────────────────────────────────────────────────
  /// 通用小圆钮（`GlassDimensions.iconButtonSize = 44.dp`）。
  static const double fabSize = 44;
  static const double fabIcon = 22;

  // ── 播放页 ──────────────────────────────────────────────────────────────
  /// 封面占屏宽的比例。MeiloX 实机量出来是 528/720 ≈ 0.73（截图里封面左缘
  /// x=96、右缘 x=624），原先按 (360-56)/360 算出的 0.845 明显偏大，
  /// 播放页会顶到两侧、把标题挤成两行。
  static const double coverWidthRatio = 0.73;

  /// 封面下方两颗磨砂圆按钮的直径。
  static const double glassButton = 44;

  /// 主播放键直径（白圆 + 黑图标）。
  static const double playButton = 72;

  /// 进度条高度。
  static const double progressHeight = 3;

  // ── 动效（`GlasmioMotion.spring() = spring(dampingRatio 0.8, StiffnessLow)`）──
  static const Duration fast = Duration(milliseconds: 180);
  static const Duration normal = Duration(milliseconds: 260);
  static const Duration slow = Duration(milliseconds: 420);

  /// 强调色切换：Theme.kt `animateColorAsState(seedColor, tween(600))`。
  static const Duration accentMorph = Duration(milliseconds: 600);

  /// 页面背景渐变（仅「渐变」风格用）。solid 时退化成两条同色（等于平色），
  /// 这样调用点可以统一走 pageDecoration，不必自己判断风格。
  /// 由任意种子色算一档「纸面」：色相取种子、彩度压到纸面能承受的范围。
  static Color _seedTone(Color seed, double tone, double mult) {
    final hct = Hct.fromInt(seed.toARGB32());
    final tint = hct.chroma < 4
        ? 2.5
        : (hct.chroma * (vividCover ? 1.0 : 0.6))
              .clamp(8.0, vividCover ? 72.0 : 40.0)
              .toDouble();
    return Color(Hct.from(hct.hue, tint * mult, tone).toInt());
  }

  /// 两族封面色相之间的 HCT 短弧中点色：避免互补色（红→蓝 / 橙→青）在
  /// sRGB 直线插值时中段塌成脏灰。
  static Color _bridgeSeedTone(
    Color seed1,
    Color seed2,
    double tone,
    double mult,
  ) {
    final a = Hct.fromInt(seed1.toARGB32());
    final b = Hct.fromInt(seed2.toARGB32());
    final double diff = ((b.hue - a.hue + 540.0) % 360.0) - 180.0;
    final double midHue = (a.hue + diff * 0.5 + 360.0) % 360.0;
    final double avgChroma = (a.chroma + b.chroma) * 0.5;
    final double tint = avgChroma < 4
        ? 2.5
        : (avgChroma * (vividCover ? 1.0 : 0.6))
              .clamp(8.0, vividCover ? 72.0 : 40.0)
              .toDouble();
    return Color(Hct.from(midHue, tint * mult, tone).toInt());
  }

  static LinearGradient pageGradient(bool dark) {
    final s = _surfaces(dark);
    final preset = activePreset;
    final List<Color> colors;
    List<double>? stops;
    if (activeStyle == ThemeStyle.gradient && preset.seed2 != null) {
      // 封面取色双色渐变：左上主色氛围光 → HCT 短弧中段过渡 → 右下第二色相。
      stops = const <double>[0.0, 0.48, 1.0];
      colors = dark
          ? <Color>[
              _seedTone(
                preset.seed,
                vividCover ? 30.0 : 22.0,
                vividCover ? 1.05 : 0.95,
              ),
              _bridgeSeedTone(
                preset.seed,
                preset.seed2!,
                vividCover ? 16.5 : 12.0,
                vividCover ? 0.95 : 0.85,
              ),
              _seedTone(
                preset.seed2!,
                vividCover ? 9.5 : 7.5,
                vividCover ? 1.0 : 0.9,
              ),
            ]
          : <Color>[
              _seedTone(
                preset.seed,
                vividCover ? 85.5 : 91.0,
                vividCover ? 0.95 : 0.75,
              ),
              _bridgeSeedTone(
                preset.seed,
                preset.seed2!,
                vividCover ? 91.5 : 94.8,
                vividCover ? 0.75 : 0.58,
              ),
              _seedTone(
                preset.seed2!,
                vividCover ? 88.2 : 92.6,
                vividCover ? 0.88 : 0.68,
              ),
            ];
    } else if (activeStyle == ThemeStyle.gradient && !preset.neutral) {
      // 单色封面 / 彩色预设渐变：顶部柔和氛围光 → 中段主纸面 → 底部沉稳/清透收尾。
      stops = const <double>[0.0, 0.48, 1.0];
      colors = dark
          ? <Color>[
              _seedTone(
                preset.seed,
                vividCover ? 26.0 : 20.0,
                vividCover ? 1.0 : 0.92,
              ),
              s.page,
              _seedTone(
                preset.seed,
                vividCover ? 7.5 : 6.0,
                vividCover ? 0.85 : 0.75,
              ),
            ]
          : <Color>[
              _seedTone(
                preset.seed,
                vividCover ? 86.5 : 91.5,
                vividCover ? 0.92 : 0.72,
              ),
              s.page,
              _seedTone(
                preset.seed,
                vividCover ? 93.5 : 96.2,
                vividCover ? 0.62 : 0.45,
              ),
            ];
    } else if (activeStyle == ThemeStyle.gradient) {
      colors = <Color>[
        dark ? s.elevated : s.plain,
        dark ? s.page : s.placeholder,
      ];
    } else {
      colors = <Color>[s.page, s.page];
    }
    return LinearGradient(
      begin: activeStyle == ThemeStyle.gradient && !preset.neutral
          ? Alignment.topLeft
          : Alignment.topCenter,
      end: activeStyle == ThemeStyle.gradient && !preset.neutral
          ? Alignment.bottomRight
          : Alignment.bottomCenter,
      colors: colors,
      stops: stops,
    );
  }

  /// 全局背景层的统一描述：纯色风格给 color，渐变风格给 gradient。
  /// 页面根 / 主壳 / `MaterialApp.builder` 都读它，保证整站背景同源。
  static BoxDecoration pageDecoration(bool dark) =>
      activeStyle == ThemeStyle.gradient
      ? BoxDecoration(gradient: pageGradient(dark))
      : BoxDecoration(color: page(dark));

  /// 画布**最顶端**那一帧的颜色：渐变风格取渐变起点，纯色风格就是 [page]。
  ///
  /// 顶栏的渐进遮罩落在页面最上沿，必须与画布那一处同色，否则滚起来会看到
  /// 一条比背景深/浅一档的横带（纯色风格下恒等于 [page]，行为不变）。
  static Color pageTop(bool dark) => pageGradient(dark).colors.first;

  /// 首页 / 发现页的背景：纯色风格与 [page] 同色（[plainPage] 已对齐），
  /// 渐变风格统一走主题渐变 —— 四个主 Tab 的画布现在完全同源，
  /// 切换时不会再出现首页白、书库灰的跳色。
  static BoxDecoration plainDecoration(bool dark) =>
      activeStyle == ThemeStyle.gradient
      ? BoxDecoration(gradient: pageGradient(dark))
      : BoxDecoration(color: plainPage(dark));

  /// Hero 卡图片上的压暗渐变：让白字在任意封面上都读得出来。
  static const LinearGradient heroScrim = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: <Color>[Color(0x00000000), Color(0x33000000), Color(0xB8000000)],
    stops: <double>[0.0, 0.45, 1.0],
  );

  /// 播放页封面取色背景的压暗层（MeiloX 播放页是深色玻璃感）。
  static const LinearGradient playerScrim = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: <Color>[Color(0x66000000), Color(0x99000000), Color(0xCC000000)],
  );

  // 这里曾经有一支 brand = AppColors.brand（暖玫红 #E05672）当强调色兜底。
  // 静态常量读不到主题深浅，结果设置页的图标片是系统红、抽屉里的徽标却是
  // 玫红，同一屏里两种强调色。强调色统一走 iosAccent(context) /
  // SkinController.accentFor(isDark)；拿不到 context 的地方用 [accentDefault]。
}
