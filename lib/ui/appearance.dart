/// 「外观」页 —— 逐条照 MeiloX 的 AppearanceSettingsScreen.kt 与 IosLists.kt。
///
/// 为什么它必须是独立一整页：这一页的版式是 GlasmioPinnedListPage 那一套
/// （随滚动折叠的大标题 + 通栏列表 + iOS 自绘控件），与设置目录那套
/// 44dp 图标片行不同源；色点和滑杆也塞不进一行里。
///
/// 玻璃纪律：整页没有一层 BackdropFilter —— 顶栏是「渐进不透明页色」（滚起来
/// 才上色），行一律不铺底。大面积内容区铺玻璃会毁掉纸面对比度
/// （docs/ui-design.md:3）。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ios/app_icons.dart';
import '../core/dock_tint.dart';
import '../core/liquid_glass.dart';
import '../core/liquid_reveal_path.dart';
import '../core/liquid_theme_reveal.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../core/nav_glass_shell.dart';
import '../core/skin_controller.dart';
import '../core/theme_controller.dart';
import '../core/theme_preset.dart';
import '../state.dart';
import 'common.dart' show kAmbientBreath;
import 'ios/kit.dart';
import 'liquid_reveal_preview.dart';
import 'pressable.dart';
import 'toast.dart';

export 'ios/kit.dart';

/// 单行最小高 52dp；带副标 68dp。
const double _rowHeight = 52;

/// 顶栏内容高 62dp（不含状态栏），IosPinnedListPage 的 toolbar。
const double _toolbarContent = 62;

/// 折叠进度分母：滚动 56dp 完成大标题 → 居中标题的交接。
const double _collapseDistance = 56;

/// 分组标题条高 39dp。
const double _sectionHeaderHeight = 39;

/// 字间距滑杆步进（源码 0..1.4 分 7 档）。
const double _trackingStep = 0.2;

const Color _transparent = Color(0x00000000);

String _modeLabel(ThemeMode mode) => switch (mode) {
  ThemeMode.system => '跟随系统',
  ThemeMode.light => '浅色模式',
  ThemeMode.dark => '深色模式',
};

/// 强调色候选项：一个中文名 + 一个种子色。
class AccentChoice {
  const AccentChoice(this.name, this.color);

  final String name;
  final Color color;
}

/// 强调色候选：第一个是皮肤默认色（核心层真值，不在这里写色值）。
///
/// 色板从早年 8 点扩到 21 点，按色相环从冷到暖、中性收尾排布：靛蓝→青、
/// 绿、黄→红、粉→紫、棕灰。既覆盖 iOS 系统色，也补了更深更饱和的宝石色
/// （森绿 / 琥珀 / 朱红 / 靛蓝 / 紫罗兰）。默认那一格仍是随亮度反转的墨色。
/// 选中后由 MeiloAccent.forSeed 统一做 ≥4.5:1 对比度校正，故这里放心放高饱和值。
const List<AccentChoice> kAccentChoices = <AccentChoice>[
  AccentChoice('默认', MeiloSkin.accentDefault),
  // 靛蓝 → 青
  AccentChoice('靛蓝', Color(0xFF5E5CE6)),
  AccentChoice('蓝', Color(0xFF0A84FF)),
  AccentChoice('天蓝', Color(0xFF32ADE6)),
  AccentChoice('青', Color(0xFF64D2FF)),
  AccentChoice('薄荷', Color(0xFF00C7BE)),
  // 绿
  AccentChoice('绿', Color(0xFF30D158)),
  AccentChoice('森绿', Color(0xFF248A3D)),
  AccentChoice('青柠', Color(0xFFA4D007)),
  // 黄 → 红
  AccentChoice('黄', Color(0xFFFFD60A)),
  AccentChoice('琥珀', Color(0xFFFFB020)),
  AccentChoice('橙', Color(0xFFFF9F0A)),
  AccentChoice('珊瑚', Color(0xFFFF6B4A)),
  AccentChoice('朱红', Color(0xFFFF453A)),
  AccentChoice('玫红', Color(0xFFFF375F)),
  // 粉 → 紫
  AccentChoice('粉', Color(0xFFFF2D95)),
  AccentChoice('品红', Color(0xFFE040FB)),
  AccentChoice('紫', Color(0xFFBF5AF2)),
  AccentChoice('紫罗兰', Color(0xFF8B5CF6)),
  // 中性
  AccentChoice('棕', Color(0xFFA2845E)),
  AccentChoice('灰', Color(0xFF8E8E93)),
];

/// 跟随封面的写法（动态主题开着时强调色不是手选的）。
const String kAccentFollowCover = '跟随封面';

String? accentNameOf(Color accent) {
  for (final choice in kAccentChoices) {
    if (choice.color.toARGB32() == accent.toARGB32()) return choice.name;
  }
  return null;
}

/// 设置页入口行的那句副标。
String accentSummaryOf(SkinController? skin) {
  if (skin == null) return kAccentFollowCover;
  final name = accentNameOf(skin.accent);
  if (skin.dynamicTheme && (name == null || name == '默认')) {
    return kAccentFollowCover;
  }
  if (name == null) return '自定义色调';
  return '强调色 · $name';
}

Color _onAccent(Color color) =>
    color.computeLuminance() > 0.5 ? Colors.black : Colors.white;

/// 一键风格方案：把「材质 + 动效」的几个开关打包成三种常见取向。
///
/// 单看「导航栏材质」「动态封面」「动态背景静止」三行，用户得自己推演出
/// 「省电该怎么配」。三张卡回答的是同一个问题的三种答案，一次点完。
enum _ScenePreset {
  apple('apple', '经典极简纯色', '纯色 · 不做动效', AppIcons.glass),
  frosted('frosted', '极速磨砂省电', '磨砂 · 静止封面', AppIcons.blur),
  liquid('liquid', '液态玻璃沉浸', '折射 · 动态封面', AppIcons.sparkle);

  const _ScenePreset(this.id, this.title, this.subtitle, this.icon);

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
}

/// 深浅判断只有一处：Theme.of(context).brightness（见 theme_controller.dart）。
bool _isDark(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;

class AppearancePage extends StatefulWidget {
  const AppearancePage({
    super.key,
    this.skin,
    this.themeController,
    this.state,
  });

  final SkinController? skin;
  final ThemeController? themeController;

  /// 液态玻璃总开关的真值在 [AppState]（设备性能自动降级也写在那边），
  /// 这里只读它、写它。单测裸 pump 这一页时可以为空，开关退回全局量。
  final AppState? state;

  /// 独立推一整页：它有自己的一套版式，塞进设置那 44dp 行里两边节奏都会塌。
  static Route<void> route({
    SkinController? skin,
    ThemeController? themeController,
    AppState? state,
  }) => MaterialPageRoute<void>(
    builder: (_) => AppearancePage(
      skin: skin,
      themeController: themeController,
      state: state,
    ),
  );

  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  // 单测会裸 pump 这一页（树上没有 SkinScope），兜底实例保证不炸。
  //
  // 必须**懒建**：构造一个 SkinController 是有副作用的旧包袱（曾经会把默认
  // 材质档写进全局 [kNavBarMaterial]）。这一页绝大多数时候都拿着注入的
  // `widget.skin` 或 SkinScope 里那个真 controller，dev 里再 new 一个纯粹是
  // 白造一个没人监听的实例。
  SkinController? _ownSkin;
  SkinController get _effectiveOwnSkin => _ownSkin ??= SkinController();
  final ThemeController _ownTheme = ThemeController();

  final ScrollController _scroll = ScrollController();

  /// 折叠进度 0..1，只给顶栏和大标题用 —— 免得整个页面跟着滚动重建。
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);

  /// 主题切换按钮锚点：让液体直接从对应按钮底部流出。
  final GlobalKey _themePopupKey = GlobalKey();
  final GlobalKey _quickToggleKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_syncProgress);
  }

  @override
  void dispose() {
    _scroll.removeListener(_syncProgress);
    _scroll.dispose();
    _progress.dispose();
    // 只关自己造的那一个：注入的 controller 寿命归调用方。
    _ownSkin?.dispose();
    _ownTheme.dispose();
    super.dispose();
  }

  /// 液态玻璃总开关此刻的值：有 AppState 就读它，没有就退回全局量。
  bool get _hiTransOn => widget.state?.hiTransGlass ?? kGlassHiTrans;

  /// 播放页动态背景的「静止模式」真值（源码 `MeshStaticModeKey`）。
  bool get _meshStaticOn => widget.state?.meshStatic ?? false;

  void _setMeshStatic(bool value) {
    widget.state?.markMeshStatic(value);
    setState(() {});
  }

  /// 封面环境光的真值：有 AppState 读它，没有就退回全局量。
  bool get _ambientOn => widget.state?.ambientBreath ?? kAmbientBreath;

  void _setAmbient(bool value) {
    widget.state?.markAmbientBreath(value);
    kAmbientBreath = value;
    setState(() {});
  }

  /// 视觉上真正生效的材质档。
  ///
  /// `navGlassShell` 的判据是「材质档 = liquid **且** [kGlassHiTrans] 为真」——
  /// 总开关关着时，liquid 会被整条降级成 [SolidNavSurface]。所以「显示哪一档」
  /// 必须按同一条口径算：否则总开关关掉后分段仍停在「液态玻璃」，用户看到的是
  /// 一块纯色面配一个「液态玻璃」的勾，点它还会因为「值没变」直接 return，
  /// 变成一次真正的死点击。
  NavBarMaterial _displayedMaterial(SkinController skin) =>
      skin.navBarMaterial == NavBarMaterial.liquid && !_hiTransOn
      ? NavBarMaterial.solid
      : skin.navBarMaterial;

  /// 换一档底栏材质。
  ///
  /// 选「液态玻璃」时顺手把总开关点亮：`navGlassShell` 的判据是
  /// 「材质档 = liquid 且 [kGlassHiTrans] 为真」，总开关关着时这一档会被降级
  /// 成纯色面 —— 用户点了「液态玻璃」却什么都没变，只会以为设置坏了。
  void _setMaterial(NavBarMaterial material, SkinController skin) {
    // 判据是**显示**出来的那一档，不是字段值：总开关关着时字段还是 liquid、
    // 显示已经是纯色，此时点「纯色」不该再提示一次「已切到纯色」。
    if (_displayedMaterial(skin) == material) return;
    HapticFeedback.selectionClick();
    skin.setNavBarMaterial(material);
    if (material == NavBarMaterial.liquid && !_hiTransOn) _setHiTrans(true);
    setState(() {});
    showToast('底栏材质：${material.label}');
  }

  /// 一键套用风格方案。
  Future<void> _applyScene(_ScenePreset scene, SkinController skin) async {
    HapticFeedback.selectionClick();
    switch (scene) {
      case _ScenePreset.frosted:
        // 只动「材质 + 动效」两项，绝不碰 themeSource / preset：播放页背景
        // 与全局主题是两条独立的线，套一个省电方案不该顺手改掉全局配色。
        await skin.setNavBarMaterial(NavBarMaterial.frosted);
        await skin.setAnimatedArt(false);
        _setMeshStatic(true);
        showToast('已套用极速磨砂省电方案');
      case _ScenePreset.liquid:
        await skin.setNavBarMaterial(NavBarMaterial.liquid);
        _setHiTrans(true);
        // 「液态玻璃沉浸」= 折射 + **动起来**：静止模式若还开着，播放页那颗
        // 网格会冻在原地，方案名与实拍对不上。
        _setMeshStatic(false);
        await skin.setGlass(true);
        await skin.setAnimatedArt(true);
        showToast('已套用液态玻璃沉浸方案');
      case _ScenePreset.apple:
        await skin.setNavBarMaterial(NavBarMaterial.solid);
        _setHiTrans(false);
        await skin.setAnimatedArt(false);
        showToast('已套用经典极简纯色方案');
    }
    if (mounted) setState(() {});
  }

  /// 这套方案此刻是否已经生效（三张卡右上角打勾用）。
  bool _sceneActive(_ScenePreset scene, SkinController skin) => switch (scene) {
    _ScenePreset.frosted =>
      skin.navBarMaterial == NavBarMaterial.frosted &&
          !skin.animatedArt &&
          _meshStaticOn,
    _ScenePreset.liquid =>
      skin.navBarMaterial == NavBarMaterial.liquid &&
          _hiTransOn &&
          skin.glass &&
          skin.animatedArt &&
          // 「液态玻璃沉浸」= 折射 + 动起来：网格冻住时方案名与实拍对不上，
          // 打勾也不能算数。
          !_meshStaticOn,
    _ScenePreset.apple =>
      skin.navBarMaterial == NavBarMaterial.solid &&
          !_hiTransOn &&
          !skin.animatedArt,
  };

  /// 开/关总开关。
  ///
  /// 真值落在 [AppState.markHiTransGlass]（会落盘 + 通知 Shell 重画底栏），
  /// 全局量 [kGlassHiTrans] 是材质层（[navGlass] / [trackGlass]）的同步读口
  /// —— 两处都得写，材质是每帧现读的。没有 AppState 时只动全局量，单测照样能过。
  void _setHiTrans(bool value) {
    final s = widget.state;
    if (s == null) {
      kGlassHiTrans = value;
    } else {
      s.markHiTransGlass(value);
      kGlassHiTrans = value;
    }
    setState(() {});
  }

  void _syncProgress() {
    if (!_scroll.hasClients) return;
    final next = (_scroll.offset / _collapseDistance).clamp(0.0, 1.0);
    // 亚像素抖动不必通知：顶栏每帧重建白烧一遍重绘。
    if ((next - _progress.value).abs() < 0.002) return;
    _progress.value = next;
  }

  @override
  Widget build(BuildContext context) {
    // 整页订阅三个可变源：皮肤（主题来源 / 强调色 / 材质）、主题控制器
    // （浅色 / 深色 / 跟随系统）、以及 AppState 的结构变更。
    //
    // 之前只依赖 SkinScope 的 InheritedNotifier：同亮度下把「跟随系统」切成
    // 「浅色」，ThemeController 通知了、页面却因为皮肤没变而不重建 ——
    // 主题那一行的下拉菜单还停在上一个选项，得退出重进才刷新。
    final scoped = SkinScope.maybeOf(context);
    final skin = widget.skin ?? scoped ?? _effectiveOwnSkin;
    final theme = widget.themeController ?? _ownTheme;
    final state = widget.state;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        skin,
        theme,
        if (state != null) state.structuralChanges,
      ]),
      builder: (context, _) => _buildBody(context, skin: skin, theme: theme),
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required SkinController skin,
    required ThemeController theme,
  }) {
    final dark = _isDark(context);
    final tracking = skin.letterSpacing;
    // 读 viewPadding 而不是 padding：本页没有键盘，也要让内容钻到状态栏下面。
    final insets = MediaQuery.viewPaddingOf(context);
    final toolbar = insets.top + _toolbarContent;

    // 画布与全站同源：纯色风格是一层实色，渐变 / 封面取色风格是一整块渐变。
    // Scaffold 自己铺透明底，避免它那层平色把渐变盖掉（以前纯色、渐变两种
    // 风格下这一页的顶栏与页面根会差一档，看起来像贴了一条色带）。
    return DecoratedBox(
      decoration: MeiloSkin.pageDecoration(dark),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            Positioned.fill(
              // 用 SingleChildScrollView + Column 而不是 ListView：这一页只有
              // 四段列表，节点很少，没必要走懒加载。而懒加载会把折叠线以下的
              // 行整段挡在 widget 树外 —— 色板从 8 点扩到 21 点后页面变长，
              // 界面那段被挤出预构建缓存，测试里的 find.text / ensureVisible 就找
              // 不到它了。一次性铺开节点，滚动行为（Bouncing + 顶栏折叠进度）
              // 完全不变，代价可以忽略。
              child: SingleChildScrollView(
                controller: _scroll,
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                padding: EdgeInsets.fromLTRB(
                  MeiloSkin.pagePad,
                  toolbar + 10,
                  MeiloSkin.pagePad,
                  insets.bottom + 24,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _largeTitle(dark, tracking),
                    const SizedBox(height: MeiloSkin.gapSection),
                    _sectionLabel(dark, tracking, '主题'),
                    _themeCard(dark, tracking, skin, theme),
                    const SizedBox(height: MeiloSkin.gapSection),
                    // 风格方案紧跟主题：它就是一键把「主题之外的材质与动效」
                    // 打包好，属于用户进来第一眼要看到的东西。
                    _sectionLabel(dark, tracking, '风格方案'),
                    _sceneStrip(dark, tracking, skin),
                    const SizedBox(height: MeiloSkin.gapSection),
                    _sectionLabel(dark, tracking, '底部导航栏与播放条'),
                    _barPreview(dark, tracking, skin),
                    const SizedBox(height: 12),
                    _barCard(dark, tracking, skin),
                    const SizedBox(height: MeiloSkin.gapSection),
                    _sectionLabel(dark, tracking, '界面与玻璃'),
                    _interfaceCard(dark, tracking, skin),
                    const SizedBox(height: MeiloSkin.gapSection),
                    _sectionLabel(dark, tracking, '播放页'),
                    _playerCard(dark, tracking, skin),
                    const SizedBox(height: MeiloSkin.gapSection),
                    // 液体切换与音效排在后面：它是「换主题时那一下」的动效与
                    // 音效，属于细调，不该挡在旗舰方案与底栏之前。
                    _sectionLabel(dark, tracking, '液体切换与音效'),
                    _liquidCard(dark, tracking, skin, theme),
                    const SizedBox(height: MeiloSkin.gapSection),
                    _resetCard(dark, tracking, skin),
                  ],
                ),
              ),
            ),
            _topBar(dark, tracking, toolbar, insets.top),
          ],
        ),
      ),
    );
  }

  // ── 顶栏 ────────────────────────────────────────────────────────────────
  /// 折叠大标题：progress = offset / 56dp。
  ///
  /// 大标题 alpha 1-p、scale 1-0.04p、blur 6p、上移 10dp；顶栏居中标题
  /// alpha p、scale 0.92+0.08p、blur 8dp(1-p) —— 两边同时做，交接处才不断帧。
  Widget _largeTitle(bool dark, double tracking) => AnimatedBuilder(
    animation: _progress,
    builder: (context, child) {
      final p = _progress.value;
      return Opacity(
        opacity: 1 - p,
        child: Transform.translate(
          offset: Offset(0, -10 * p),
          child: Transform.scale(
            scale: 1 - 0.04 * p,
            alignment: Alignment.centerLeft,
            child: child,
          ),
        ),
      );
    },
    child: Text(
      '外观',
      style: MeiloType.largeTitle(tracking)
          .copyWith(color: MeiloSkin.text(dark)),
    ),
  );

  Widget _topBar(bool dark, double tracking, double toolbar, double statusBar) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: AnimatedBuilder(
        animation: _progress,
        builder: (context, _) {
          final p = _progress.value;
          return SizedBox(
            height: toolbar,
            child: Stack(
              children: [
                // 渐进遮罩：只有滚起来才上色，静止时纸面保持干净。不叠模糊 ——
                // 半透明 + 模糊会让滚上来的正文变成一团灰影，直接走到不透明页色
                // 才能把字干净遮住（1.6 倍提前量，p≈0.63 之后即实心）。
                //
                // 它只是视觉层，不参与命中：内容本来就会滑到它底下，一旦这里
                // 吸收点击，滚到顶部的行就再也点不到（真机上「点了没反应」，
                // 测试里是行被顶栏盖住）。可交互的返回钮与折叠标题各有自己的
                // 命中区，不需要这层代劳。
                if (p > 0)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        // 与画布最顶端同色（纯色风格 = page，渐变风格 = 渐变起点）：
                        // 顶栏渐显时不会出现一条比背景深/浅一档的横带。
                        color: MeiloSkin.pageTop(dark)
                            .withValues(alpha: (p * 1.6).clamp(0.0, 1.0)),
                      ),
                    ),
                  ),
                Positioned(
                  top: statusBar,
                  left: 0,
                  right: 0,
                  child: SizedBox(
                    height: _toolbarContent,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Opacity(
                          opacity: p,
                          child: Transform.scale(
                            scale: 0.92 + 0.08 * p,
                            child: Text(
                              '外观',
                              style: MeiloType.headline(tracking)
                                  .copyWith(color: MeiloSkin.text(dark)),
                            ),
                          ),
                        ),
                        Positioned(
                          left: MeiloSkin.pagePad,
                          child: _backButton(dark),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 返回圆钮保持不透明：它是按钮，不是玻璃（docs/ui-design.md:3 只给三处）。
  Widget _backButton(bool dark) => Semantics(
    button: true,
    label: '返回设置',
    child: Pressable(
      onTap: () {
        HapticFeedback.selectionClick();
        Navigator.of(context).maybePop();
      },
      builder: (context, pressed) => Container(
        width: MeiloSkin.iconButton,
        height: MeiloSkin.iconButton,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: dark
              ? MeiloSkin.elevated(true).withValues(alpha: pressed ? 0.8 : 1)
              : MeiloSkin.card(false).withValues(alpha: pressed ? 0.86 : 1),
          shape: BoxShape.circle,
          boxShadow: dark
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ],
        ),
        child: Icon(
          AppIcons.chevronLeft,
          size: 24,
          color: MeiloSkin.text(dark),
        ),
      ),
    ),
  );

  // ── 分组 ────────────────────────────────────────────────────────────────
  Widget _sectionLabel(bool dark, double tracking, String label) => SizedBox(
    height: _sectionHeaderHeight,
    child: Align(
      alignment: Alignment.bottomLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: Text(
          label,
          style: MeiloType.headline(tracking)
              .copyWith(color: MeiloSkin.sub(dark)),
        ),
      ),
    ),
  );

  Widget _themeCard(
    bool dark,
    double tracking,
    SkinController skin,
    ThemeController theme,
  ) => IosPlainList(
    children: [
      IosListRow(
        // 渲染一律用按亮度校正过的强调色；skin.accent 只是用户选的种子色。
        leading: IosGlyph(AppIcons.theme),
        title: '主题',
        trailing: IosPopUpButton<ThemeMode>(
          key: _themePopupKey,
          options: const [ThemeMode.system, ThemeMode.light, ThemeMode.dark],
          selected:
              LiquidThemeRevealScope.maybeOf(context)
                  ?.effectiveThemeMode(theme.themeMode) ??
              theme.themeMode,
          labelOf: _modeLabel,
          onChanged: (mode) {
            final LiquidThemeRevealController? reveal =
                LiquidThemeRevealScope.readOf(context);
            if (reveal != null) {
              reveal.requestThemeMode(
                context: context,
                currentMode: theme.themeMode,
                targetMode: mode,
                origin: LiquidThemeRevealController.originFromKey(
                  _themePopupKey,
                ),
                // 等待弹出菜单退场后再抓取底图，避免菜单残影留在底层快照里。
                delayBeforeCapture: const Duration(milliseconds: 220),
                onCommit: theme.setThemeMode,
              );
            } else {
              theme.setThemeMode(mode);
            }
            showToast('主题已切换为：${_modeLabel(mode)}');
          },
        ),
      ),
      IosListRow(
        leading: IosGlyph(AppIcons.theme),
        title: '主题来源',
        trailing: IosPopUpButton<ThemeSource>(
          options: const [ThemeSource.preset, ThemeSource.cover],
          selected: skin.themeSource,
          labelOf: themeSourceLabel,
          onChanged: (source) {
            skin.setThemeSource(source);
            showToast('主题来源：${themeSourceLabel(source)}');
          },
        ),
      ),
      IosListRow(
        leading: IosGlyph(AppIcons.appearance),
        title: '配色主题',
        enabled: skin.themeSource == ThemeSource.preset,
        trailing: Text(
          skin.themeSource == ThemeSource.cover ? '跟随封面' : skin.preset.name,
          style: MeiloType.body(tracking).copyWith(color: MeiloSkin.sub(dark)),
        ),
        footer: _themeSwatches(dark, skin),
      ),
      IosListRow(
        leading: IosGlyph(AppIcons.theme),
        title: '主题风格',
        trailing: IosPopUpButton<ThemeStyle>(
          options: const [ThemeStyle.solid, ThemeStyle.gradient],
          selected: skin.themeStyle,
          labelOf: themeStyleLabel,
          onChanged: (style) {
            skin.setThemeStyle(style);
            showToast('主题风格：${themeStyleLabel(style)}');
          },
        ),
      ),
      IosListRow(
        leading: IosGlyph(AppIcons.equalizer),
        title: '歌曲动态主题',
        onTap: () {
          HapticFeedback.selectionClick();
          skin.setDynamicTheme(!skin.dynamicTheme);
        },
        trailing: ExcludeSemantics(
          child: IgnorePointer(
            child: IosSwitch(
              value: skin.dynamicTheme,
              onChanged: skin.setDynamicTheme,
            ),
          ),
        ),
      ),
      IosListRow(
        leading: IosGlyph(AppIcons.accent),
        title: '强调色',
        // 动态主题开着时强调色由封面算出来，手选没有意义 —— 源码同样禁用这行。
        enabled: !skin.dynamicTheme,
        trailing: Text(
          skin.dynamicTheme
              ? kAccentFollowCover
              : (accentNameOf(skin.accent) ?? '自定义'),
          style: MeiloType.body(tracking).copyWith(color: MeiloSkin.sub(dark)),
        ),
        footer: _accentDots(dark, skin),
      ),
      IosListRow(
        leading: IosGlyph(AppIcons.appearance),
        title: '封面取色风格',
        enabled: skin.themeSource == ThemeSource.cover,
        trailing: IosPopUpButton<CoverMood>(
          // 行级的 enabled 只挡住「点整行」，这枚菜单自带 GestureDetector，
          // 不显式传它就仍能弹出改值 —— 主题不是封面取色时这个档位没有意义。
          enabled: skin.themeSource == ThemeSource.cover,
          options: const [CoverMood.calm, CoverMood.vivid],
          selected: skin.coverMood,
          labelOf: coverMoodLabel,
          onChanged: (m) {
            skin.setCoverMood(m);
            showToast('封面取色风格：${coverMoodLabel(m)}');
          },
        ),
      ),
      IosListRow(
        leading: Text(
          'AA',
          style: MeiloType.style(
            size: 18,
            weight: FontWeight.w600,
            color: skin.accentFor(dark),
            tracking: tracking,
          ),
        ),
        title: '界面字间距',
        trailing: Text(
          // 源码 "%1$.1f sp"：绝对值带一位小数，不带单位会被当成倍率。
          '${skin.letterSpacing.toStringAsFixed(1)} sp',
          style: MeiloType.body(tracking).copyWith(color: MeiloSkin.sub(dark)),
        ),
        footer: Transform.translate(
          // 源码 GlasmioSlider 整体下移 6dp，与上面的标题拉开呼吸。
          offset: const Offset(0, 6),
          child: IosSlider(
            value: skin.letterSpacing,
            max: MeiloType.maxTracking,
            step: _trackingStep,
            onChanged: skin.setLetterSpacing,
          ),
        ),
      ),
    ],
  );

  /// 液体主题切换与同步音效区块：提供一键快速切换、默认关闭的同步音效开关、
  /// 音量调节与简短试听，以及可操作预览页入口。
  Widget _liquidCard(
    bool dark,
    double tracking,
    SkinController skin,
    ThemeController theme,
  ) {
    final Color accent = skin.accentFor(dark);
    return IosPlainList(
      children: [
        IosListRow(
          leading: IosGlyph(AppIcons.theme),
          title: '浅色 / 深色切换',
          subtitle: '从按钮下方液体流出完成主题过渡。',
          trailing: KeyedSubtree(
            key: _quickToggleKey,
            child: IosRowAction(
              label: dark ? '切至浅色' : '切至深色',
              color: accent,
              onTap: () {
                HapticFeedback.selectionClick();
                final LiquidThemeRevealController? reveal =
                    LiquidThemeRevealScope.readOf(context);
                if (reveal != null) {
                  reveal.toggleLightDark(
                    context: context,
                    currentMode: theme.themeMode,
                    origin: LiquidThemeRevealController.originFromKey(
                      _quickToggleKey,
                    ),
                    onCommit: theme.setThemeMode,
                  );
                } else {
                  theme.setThemeMode(dark ? ThemeMode.light : ThemeMode.dark);
                }
              },
            ),
          ),
        ),
        IosListRow(
          leading: IosGlyph(
            skin.liquidSound ? AppIcons.volumeUp : AppIcons.volumeOff,
          ),
          title: '液体切换音效',
          subtitle: '默认关闭；开启后随流出、水花、上涨与收尾同步发声。',
          onTap: () {
            HapticFeedback.selectionClick();
            skin.setLiquidSound(!skin.liquidSound);
          },
          trailing: ExcludeSemantics(
            child: IgnorePointer(
              child: IosSwitch(
                value: skin.liquidSound,
                onChanged: skin.setLiquidSound,
              ),
            ),
          ),
        ),
        Opacity(
          opacity: skin.liquidSound ? 1 : 0.38,
          child: IgnorePointer(
            ignoring: !skin.liquidSound,
            child: IosListRow(
              leading: IosGlyph(AppIcons.volumeDown),
              title: '切换音效音量',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${(skin.liquidSoundVolume * 100).round()}%',
                    style: MeiloType.body(tracking)
                        .copyWith(color: MeiloSkin.sub(dark)),
                  ),
                  const SizedBox(width: 4),
                  IosRowAction(
                    label: '试听',
                    color: accent,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      final LiquidRevealDirection dir = dark
                          ? LiquidRevealDirection.toLight
                          : LiquidRevealDirection.toDark;
                      LiquidThemeRevealScope.readOf(context)?.previewSound(dir);
                      showToast(
                        dir == LiquidRevealDirection.toDark
                            ? '试听：浅→深（低沉水声）'
                            : '试听：深→浅（清亮水声）',
                      );
                    },
                  ),
                ],
              ),
              footer: Transform.translate(
                offset: const Offset(0, 6),
                child: IosSlider(
                  value: skin.liquidSoundVolume,
                  min: 0.0,
                  max: 1.0,
                  step: 0.05,
                  enabled: skin.liquidSound,
                  onChanged: skin.setLiquidSoundVolume,
                ),
              ),
            ),
          ),
        ),
        IosListRow(
          leading: IosGlyph(AppIcons.glass),
          title: '液体切换预览',
          subtitle: '可操作示例、滚动对齐、图表与双音色试听。',
          onTap: () {
            HapticFeedback.selectionClick();
            Navigator.of(context).push(
              LiquidRevealPreviewPage.route(
                themeController: theme,
                skin: skin,
                revealController: LiquidThemeRevealScope.readOf(context),
              ),
            );
          },
          trailing: Icon(
            AppIcons.chevronRight,
            size: 18,
            color: MeiloSkin.faint(dark),
          ),
        ),
      ],
    );
  }

  // ── 风格方案 ────────────────────────────────────────────────────────────
  /// 三张一键方案卡：材质 + 动效打包，一次点完。
  Widget _sceneStrip(bool dark, double tracking, SkinController skin) => Row(
    children: <Widget>[
      for (var i = 0; i < _ScenePreset.values.length; i++) ...<Widget>[
        if (i > 0) const SizedBox(width: 10),
        Expanded(
          child: _sceneTile(dark, tracking, skin, _ScenePreset.values[i]),
        ),
      ],
    ],
  );

  Widget _sceneTile(
    bool dark,
    double tracking,
    SkinController skin,
    _ScenePreset scene,
  ) {
    final active = _sceneActive(scene, skin);
    final accent = skin.accentFor(dark);
    final hairline = MeiloSkin.hairline(dark);
    return KeyedSubtree(
      key: ValueKey<String>('appearance-scene-${scene.id}'),
      child: Semantics(
        button: true,
        selected: active,
        label: scene.title,
        child: Pressable(
          onTap: () => _applyScene(scene, skin),
          builder: (context, pressed) => AnimatedContainer(
            duration: Motion.fast,
            height: 108,
            padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
            decoration: BoxDecoration(
              color: active
                  ? accent.withValues(alpha: dark ? 0.22 : 0.13)
                  : (pressed
                        ? MeiloSkin.segmentTrack(dark)
                        : (dark
                              ? MeiloSkin.elevated(true)
                              : MeiloSkin.card(false))),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: active ? accent.withValues(alpha: 0.75) : hairline,
                width: active ? 1.5 : 0.5,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      scene.icon,
                      size: 17,
                      color: active ? accent : MeiloSkin.sub(dark),
                    ),
                    const Spacer(),
                    if (active)
                      Icon(AppIcons.check, size: 13, color: accent)
                    else
                      const SizedBox(width: 13),
                  ],
                ),
                const SizedBox(height: 7),
                Text(
                  scene.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.footnote(tracking).copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.15,
                    color: MeiloSkin.text(dark),
                  ),
                ),
                const Spacer(),
                Text(
                  scene.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.caption1(tracking)
                      .copyWith(color: MeiloSkin.sub(dark)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── 底栏与播放条 ────────────────────────────────────────────────────────
  /// 交互式材质预览：真实材质层（[navGlassShell]）画一遍迷你播放条 + 四格底栏。
  ///
  /// 这一块不解释材质，它**就是**材质：三档之间的差别（折射 / 磨砂 / 纯色）
  /// 在同一块底纹上一眼可辨，比任何一句副标都直接。底纹不再写死薰衣草紫 /
  /// 蓝黑两套死色，改为跟随当前主题（[MeiloSkin.card] → [MeiloSkin.page]），
  /// 上面压三块高对比度专辑色卡 —— 玻璃得有东西可折射才看得出是玻璃，
  /// 轻磨砂要把色卡糊成柔团，纯色档则整块挡住，三档差异明确。
  ///
  /// 布局按真机比例：上方一条**全宽**迷你播放条，下方 Expanded 导航胶囊
  /// + 右侧等高圆形搜索钮（胶囊正圆、中性选中块只在「首页」一格）。
  Widget _barPreview(bool dark, double tracking, SkinController skin) {
    final accent = skin.accentFor(dark);
    final radius = BorderRadius.circular(18);
    return KeyedSubtree(
      key: const ValueKey<String>('appearance-bar-preview'),
      child: Container(
        // 124 - (12 + 12) 内距 - 30 播放条 - 10 间距 = 60：导航胶囊恰好是
        // 真机展开态的高度，圆角 = h / 2 也就真的是正圆。
        height: 124,
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              Color.alphaBlend(
                accent.withValues(alpha: dark ? 0.26 : 0.16),
                MeiloSkin.card(dark),
              ),
              MeiloSkin.page(dark),
            ],
          ),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            children: <Widget>[
              Positioned(left: -26, top: -44, child: _previewBlob(accent, 116)),
              Positioned(
                right: -14,
                top: -30,
                child: _previewBlob(const Color(0xFFFF9F0A), 120),
              ),
              // 模拟内容：三块高对比度色卡压在导航胶囊背后。玻璃档折成柔光、
              // 轻磨砂糊成色团、纯色档完全挡住 —— 同一块底纹上三档一目了然。
              Positioned(
                left: -10,
                right: -10,
                bottom: -14,
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: _previewSwatch(accent, const Color(0xFFFF5E7A)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _previewSwatch(
                        const Color(0xFF34C759),
                        const Color(0xFF0A84FF),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _previewSwatch(
                        const Color(0xFFFF9F0A),
                        const Color(0xFFFFD60A),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Column(
                  children: <Widget>[
                    _miniPlayer(
                      context,
                      dark,
                      accent,
                      _displayedMaterial(skin),
                      skin.glass,
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: _miniDock(context, dark, tracking, skin, accent),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 预览底纹里的一块模拟专辑封面：两色斜切 + 一道极淡白边。
  Widget _previewSwatch(Color from, Color to) => Container(
    height: 76,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(12),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[from, to],
      ),
      border: Border.all(
        color: Colors.white.withValues(alpha: 0.18),
        width: 0.5,
      ),
    ),
  );

  Widget _previewBlob(Color color, double size) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: RadialGradient(
        colors: <Color>[
          color.withValues(alpha: 0.55),
          color.withValues(alpha: 0),
        ],
      ),
    ),
  );

  /// 预览里的迷你播放条：材质与底栏同源（[navGlassShell] 的 `material`），
  /// 否则关掉液态玻璃总开关后预览会继续演一块折射玻璃。
  ///
  /// 全宽（不再写死 226 偏左）：预览里的两块面必须与真机一样铺满可用宽度，
  /// 不然「玻璃在窄条上好不好看」永远看不出问题。
  Widget _miniPlayer(
    BuildContext context,
    bool dark,
    Color accent,
    NavBarMaterial material,
    bool refract,
  ) => SizedBox(
    width: double.infinity,
    height: 30,
    child: navGlassShell(
      dark: dark,
      material: material,
      // 折射开关（skin.glass）与真机迷你条同一口径：关掉只是压平透镜，
      // 不是换成纯色面。预览若一直演折射玻璃，这个开关看起来就没生效。
      settings: refract
          ? navGlass(context, dark: dark)
          : navGlass(context, dark: dark).copyWith(
              thickness: 0,
              refractiveIndex: 1.0,
              chromaticAberration: 0,
            ),
      radius: BorderRadius.circular(15),
      height: 30,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: <Widget>[
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[accent, accent.withValues(alpha: 0.5)],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _miniBar(dark, 0.92, 4),
                  const SizedBox(height: 3),
                  _miniBar(dark, 0.56, 3),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(AppIcons.play, size: 13, color: MeiloSkin.text(dark)),
            const SizedBox(width: 6),
            Icon(AppIcons.skipNext, size: 11, color: MeiloSkin.sub(dark)),
            const SizedBox(width: 2),
          ],
        ),
      ),
    ),
  );

  Widget _miniBar(bool dark, double widthFactor, double height) =>
      FractionallySizedBox(
        widthFactor: widthFactor,
        alignment: Alignment.centerLeft,
        child: Container(
          height: height,
          decoration: BoxDecoration(
            color: MeiloSkin.sub(dark).withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(height / 2),
          ),
        ),
      );

  /// 预览里的导航胶囊：宽度自适应（Expanded 吃掉剩余宽度），高度由父级
  /// `Expanded` 给，圆角恒为 `height / 2`（正圆）。右侧搜索圆与胶囊等高。
  ///
  /// 选中块是中性透镜（[dockIndicatorColor]），强调色只落在「首页」这一格的
  /// 图标与文字上 —— 与真机底栏同一条规矩。
  Widget _miniDock(
    BuildContext context,
    bool dark,
    double tracking,
    SkinController skin,
    Color accent,
  ) {
    const icons = <IconData>[
      // 选中态用实心字形：胶囊背后那块中性透镜很淡，细线图标压在上面会糊掉。
      AppIcons.navHomeFilled,
      AppIcons.navDiscover,
      AppIcons.navLibrary,
      AppIcons.navSettings,
    ];
    const labels = <String>['首页', '发现', '书库', '设置'];
    final showLabels = skin.showDockLabels;
    final material = _displayedMaterial(skin);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double h = c.maxHeight.isFinite ? c.maxHeight : 60;
        final BorderRadius pill = BorderRadius.circular(h / 2);
        return Row(
          children: <Widget>[
            Expanded(
              child: navGlassShell(
                dark: dark,
                material: material,
                settings: skin.glass
                    ? navGlass(context, dark: dark)
                    : navGlass(context, dark: dark).copyWith(
                        // 「折射与色散」关掉时播放条必须跟着压平：这一条就贴在
                        // 底栏上方，一条有棱一条没有，看起来像两块不同的材质。
                        thickness: 0,
                        refractiveIndex: 1.0,
                        chromaticAberration: 0,
                      ),
                radius: pill,
                height: h,
                child: LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints inner) {
                    final double slot = inner.maxWidth / icons.length;
                    final double indicatorHeight = h - 8;
                    // 内层让出 4dp 横 / 3dp 纵：选中矩形与胶囊的圆角同心，不会在
                    // 左端顶到胶囊边缘变成一条被切掉一角的色带。
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 3,
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          // 中性选中块：整颗胶囊，贴在「首页」那一格。
                          Positioned(
                            left: 0,
                            top: (inner.maxHeight - indicatorHeight) / 2 - 3,
                            width: slot,
                            height: indicatorHeight,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: dockIndicatorColor(dark),
                                borderRadius: BorderRadius.circular(
                                  indicatorHeight / 2,
                                ),
                              ),
                            ),
                          ),
                          Row(
                            children: <Widget>[
                              for (var i = 0; i < icons.length; i++)
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: <Widget>[
                                      Icon(
                                        icons[i],
                                        size: showLabels ? h * 0.34 : h * 0.42,
                                        color: i == 0
                                            ? accent
                                            : MeiloSkin.sub(dark),
                                      ),
                                      if (showLabels) ...<Widget>[
                                        const SizedBox(height: 1),
                                        Text(
                                          labels[i],
                                          maxLines: 1,
                                          softWrap: false,
                                          overflow: TextOverflow.fade,
                                          style: MeiloType.caption1(tracking)
                                              .copyWith(
                                                fontSize: 8,
                                                height: 1,
                                                color: i == 0
                                                    ? accent
                                                    : MeiloSkin.sub(dark),
                                              ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(width: 8),
            // 右侧搜索圆：与导航胶囊同高、正圆，图标同样按高度取比例。
            SizedBox(
              width: h,
              height: h,
              child: navGlassShell(
                dark: dark,
                material: material,
                settings: navGlass(context, dark: dark),
                radius: BorderRadius.circular(h / 2),
                width: h,
                height: h,
                child: Center(
                  child: Icon(
                    AppIcons.search,
                    size: h * 0.36,
                    color: MeiloSkin.sub(dark),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 材质档 + 两个底栏开关：这一段的每一行都直接决定底栏怎么画。
  Widget _barCard(bool dark, double tracking, SkinController skin) {
    final material = _displayedMaterial(skin);
    final selected = switch (material) {
      NavBarMaterial.liquid => 0,
      NavBarMaterial.frosted => 1,
      NavBarMaterial.solid => 2,
    };
    String impactOf(NavBarMaterial m) => switch (m) {
      NavBarMaterial.liquid => '真折射与高光效果，视觉最通透（GPU 开销较高）',
      NavBarMaterial.frosted => '轻量磨砂模糊，关闭折射 shader 与全屏采样，显著省电流畅',
      NavBarMaterial.solid => '零模糊纯色卡片，最低渲染开销，老机型首选',
    };
    void toggleDock(VoidCallback change) {
      HapticFeedback.selectionClick();
      change();
      setState(() {});
    }

    return IosPlainList(
      children: <Widget>[
        KeyedSubtree(
          key: const ValueKey<String>('appearance-bar-material'),
          child: IosListRow(
            leading: IosGlyph(AppIcons.glass),
            title: '底栏与播放条材质',
            subtitle: impactOf(material),
            // 分段控件放行下而不是行尾：三个中文标签横排要 170dp 以上，
            // 挤在行尾会把「底栏与播放条材质」压成两行。
            footer: Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 2),
              child: IosSegmented(
                // 标签与 NavBarMaterial.liquid.label、设置页内联三段保持
                // 逐字一致：三处写的是同一个枚举，说法不该分成两套。
                labels: const <String>['液态玻璃', '轻磨砂', '纯色'],
                selected: selected,
                onChanged: (index) =>
                    _setMaterial(NavBarMaterial.values[index], skin),
              ),
            ),
          ),
        ),
        IosListRow(
          key: const ValueKey<String>('appearance-dock-auto-collapse'),
          leading: IosGlyph(AppIcons.dock),
          title: '底栏滑动自动收起',
          subtitle: '列表下翻时自动把底栏收起并与播放条合并，关闭可减少形变开销',
          onTap: () => toggleDock(
            () => skin.setDockAutoCollapse(!skin.dockAutoCollapse),
          ),
          trailing: ExcludeSemantics(
            child: IgnorePointer(
              child: IosSwitch(
                value: skin.dockAutoCollapse,
                onChanged: (v) => toggleDock(() => skin.setDockAutoCollapse(v)),
              ),
            ),
          ),
        ),
        IosListRow(
          key: const ValueKey<String>('appearance-dock-labels'),
          leading: IosGlyph(AppIcons.tune),
          title: '显示底栏文字标签',
          subtitle: '关闭后底栏仅显示图标，视觉更极简',
          onTap: () =>
              toggleDock(() => skin.setShowDockLabels(!skin.showDockLabels)),
          trailing: ExcludeSemantics(
            child: IgnorePointer(
              child: IosSwitch(
                value: skin.showDockLabels,
                onChanged: (v) => toggleDock(() => skin.setShowDockLabels(v)),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _interfaceCard(
    bool dark,
    double tracking,
    SkinController skin,
  ) => IosPlainList(
    children: [
      // 玻璃只留一个总开关。以前这里是两个同义开关：这一行（skin.glass）
      // 控底栏透镜折射、设置页「导航栏玻璃」（AppState.hiTransGlass）控
      // 材质，开一个关一个能拼出谁也说不清的四种状态，而两个名字听起来
      // 还是同一件事。现在总开关管全部玻璃层（底栏、迷你条、搜索圆钮、
      // 播放页滑槽），折射是它下面的一项。
      IosListRow(
        key: const ValueKey<String>('appearance-liquid-glass-row'),
        leading: IosGlyph(AppIcons.glass),
        title: '液态玻璃',
        subtitle: '关掉退回实心雾面。',
        onTap: () {
          HapticFeedback.selectionClick();
          _setHiTrans(!_hiTransOn);
        },
        trailing: ExcludeSemantics(
          child: IgnorePointer(
            child: IosSwitch(value: _hiTransOn, onChanged: _setHiTrans),
          ),
        ),
      ),
      // 子项：总开关关着时没有玻璃面可折射，整行压暗并停掉点击 ——
      // 与上方色点在「跟随封面」时的处理同一个手法。
      Opacity(
        opacity: _hiTransOn ? 1 : 0.38,
        child: IgnorePointer(
          ignoring: !_hiTransOn,
          child: IosListRow(
            leading: IosGlyph(AppIcons.blur),
            title: '折射与色散',
            subtitle: '关掉只是不折射。',
            onTap: () {
              HapticFeedback.selectionClick();
              skin.setGlass(!skin.glass);
            },
            trailing: ExcludeSemantics(
              child: IgnorePointer(
                child: IosSwitch(value: skin.glass, onChanged: skin.setGlass),
              ),
            ),
          ),
        ),
      ),
      // 播放页那层 mesh 流体背景的静止开关（源码 MeshStaticModeKey）。
      IosListRow(
        leading: IosGlyph(AppIcons.equalizer),
        title: '动态背景静止模式',
        subtitle: '开着就不转，省电也不晃眼。',
        onTap: () {
          HapticFeedback.selectionClick();
          _setMeshStatic(!_meshStaticOn);
        },
        trailing: ExcludeSemantics(
          child: IgnorePointer(
            child: IosSwitch(value: _meshStaticOn, onChanged: _setMeshStatic),
          ),
        ),
      ),
    ],
  );

  /// 播放页设置：与全局主题彻底分开，只控制播放页自己的背景。
  Widget _playerCard(bool dark, double tracking, SkinController skin) =>
      IosPlainList(
        children: [
          IosListRow(
            leading: IosGlyph(AppIcons.playback),
            title: '播放页背景',
            subtitle: '仅作用于播放页，与全局主题完全分开',
            trailing: IosPopUpButton<PlayerBackground>(
              options: const [
                PlayerBackground.cover,
                PlayerBackground.coverGradient,
                PlayerBackground.solid,
                PlayerBackground.gradient,
              ],
              selected: skin.playerBackground,
              labelOf: playerBackgroundLabel,
              onChanged: (mode) {
                skin.setPlayerBackground(mode);
                showToast('播放页背景：${playerBackgroundLabel(mode)}');
              },
            ),
          ),
          // 封面环境光从设置页搬进来：它和下面几条一样是「播放页长什么样」
          // 的视觉开关，分散在两页只会让人来回找。四条按「背景 → 光 → 动效 →
          // 全屏」从大到小排，与播放页里的层级一致。
          IosListRow(
            key: const ValueKey<String>('appearance-ambient-breath'),
            leading: IosGlyph(AppIcons.blur),
            title: '封面环境光',
            subtitle: '封面取色在播放页边缘缓慢呼吸，关掉更省电',
            onTap: () {
              HapticFeedback.selectionClick();
              _setAmbient(!_ambientOn);
            },
            trailing: ExcludeSemantics(
              child: IgnorePointer(
                child: IosSwitch(value: _ambientOn, onChanged: _setAmbient),
              ),
            ),
          ),
          IosListRow(
            key: const ValueKey<String>('appearance-animated-art'),
            leading: IosGlyph(AppIcons.sparkle),
            title: '动态封面',
            subtitle: '关闭后专辑、歌手与全屏播放页封面保持静止，更省电',
            onTap: () {
              HapticFeedback.selectionClick();
              skin.setAnimatedArt(!skin.animatedArt);
            },
            trailing: ExcludeSemantics(
              child: IgnorePointer(
                child: IosSwitch(
                  value: skin.animatedArt,
                  onChanged: skin.setAnimatedArt,
                ),
              ),
            ),
          ),
          IosListRow(
            key: const ValueKey<String>('appearance-full-bleed-cover'),
            leading: IosGlyph(AppIcons.image),
            title: '全屏封面',
            subtitle: '播放页顶部铺满 3:4 动态封面并融入背景',
            onTap: () {
              HapticFeedback.selectionClick();
              skin.setFullBleedCover(!skin.fullBleedCover);
            },
            trailing: ExcludeSemantics(
              child: IgnorePointer(
                child: IosSwitch(
                  value: skin.fullBleedCover,
                  onChanged: skin.setFullBleedCover,
                ),
              ),
            ),
          ),
        ],
      );

  Widget _resetCard(bool dark, double tracking, SkinController skin) =>
      IosPlainList(
        children: [
          Semantics(
            button: true,
            child: Pressable(
              onTap: () {
                HapticFeedback.selectionClick();
                skin.reset();
                // 「恢复默认」必须把不在 SkinController 里的那几个开关也拉回
                // 出厂值：液态玻璃总开关（落 AppState + 全局读口）、动态背景
                // 静止模式、封面环境光。漏掉任何一个，用户点完「恢复默认」
                // 看到的还是一块纯色底栏，只会觉得这个按钮是假的。
                _setHiTrans(true);
                _setMeshStatic(false);
                widget.state?.markAmbientBreath(true);
                kAmbientBreath = true;
                if (mounted) setState(() {});
                showToast('已恢复默认外观');
              },
              builder: (context, pressed) => Container(
                height: _rowHeight,
                alignment: Alignment.center,
                color: pressed ? MeiloSkin.segmentTrack(dark) : _transparent,
                child: Text(
                  '恢复默认',
                  style: MeiloType.body(tracking).copyWith(
                    fontWeight: FontWeight.w600,
                    color: MeiloSkin.destructive(dark),
                  ),
                ),
              ),
            ),
          ),
        ],
      );

  /// 配色主题预览块：每格是一张「纸面缩略图 + 强调点」，选中的加粗描边。
  /// 深色模式下看的是 elevated 一档，避免整格糊进深色卡。
  Widget _themeSwatches(bool dark, SkinController skin) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 10,
        children: [
          for (final preset in kThemePresets) _themeSwatch(dark, skin, preset),
        ],
      ),
    );
  }

  Widget _themeSwatch(bool dark, SkinController skin, ThemePreset preset) {
    final bool enabled = skin.themeSource == ThemeSource.preset;
    final selected = enabled && preset.id == skin.preset.id;
    final preview = MeiloSkin.surfacesOf(preset, dark);
    final Color surface = dark ? preview.elevated : preview.page;
    final Color dot = preset.neutral ? MeiloSkin.text(dark) : preset.seed;
    return Semantics(
      button: true,
      selected: selected,
      label: '配色主题 ${preset.name}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                skin.setThemePreset(preset.id);
              }
            : null,
        child: AnimatedContainer(
          duration: Motion.fast,
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? MeiloSkin.text(dark) : preview.hairline,
              width: selected ? 2 : 1,
            ),
          ),
          child: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: dot,
              shape: BoxShape.circle,
              border: Border.all(
                color: MeiloSkin.hairline(dark).withValues(alpha: 0.5),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 色点条：多色圆点自动折行，选中的打勾。
  ///
  /// 源码这一行是 PopUpButton 报色名；这里留色点是因为「一排色点打勾」是
  /// 本项目外观页的既定交互，色名摆在上一行右侧，两边不冲突。
  Widget _accentDots(bool dark, SkinController skin) {
    // 变暗交给外层那一行的 Opacity（0.38），这里只负责关掉点击 ——
    // 两层各降一次会把色点压到几乎看不见。
    final enabled = !skin.dynamicTheme;
    // 色板扩到 21 点后一行排不下，改用 Wrap 自动折行：固定 16 的水平间距
    // 与 14 的行距，7 个一行，圆点不会被挤成椭圆，也不会在窄屏上溢出。
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Wrap(
        spacing: 16,
        runSpacing: 14,
        alignment: WrapAlignment.start,
        children: [
          for (final choice in kAccentChoices)
            _accentDot(dark, skin, choice, enabled),
        ],
      ),
    );
  }

  Widget _accentDot(
    bool dark,
    SkinController skin,
    AccentChoice choice,
    bool enabled,
  ) {
    final selected = choice.color.toARGB32() == skin.accent.toARGB32();
    // 「默认」那格是墨色，得跟当前亮度走：accentDefault 只有一个浅色值（黑），
    // 直接铺在深色卡上就看不见了。
    final bool isDefault =
        choice.color.toARGB32() == MeiloSkin.accentDefault.toARGB32();
    final Color fill = isDefault ? MeiloSkin.text(dark) : choice.color;
    return Semantics(
      button: true,
      selected: selected,
      label: '强调色 ${choice.name}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                skin.setAccent(choice.color);
              }
            : null,
        child: AnimatedContainer(
          duration: Motion.fast,
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fill,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected
                  ? MeiloSkin.text(dark)
                  : MeiloSkin.hairline(dark).withValues(alpha: 0.6),
              width: selected ? 2 : 1,
            ),
          ),
          child: selected
              ? Icon(AppIcons.check, size: 15, color: _onAccent(fill))
              : null,
        ),
      ),
    );
  }
}
