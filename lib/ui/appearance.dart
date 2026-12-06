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

import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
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

/// 一键风格方案：把「液态玻璃的两个参数 + 动效」打包成三种常见取向。
///
/// 单看「折射强度」「透明度」「动态封面」三行，用户得自己推演出「清透该怎么配」。
/// 三张卡回答的是同一个问题的三种答案，一次点完 —— 取消磨砂 / 纯色之后，
/// 三种取向的差别就落在这两个连续参数上（见各枚举值的 refraction /
/// transparency）。
enum _ScenePreset {
  clear(
    'clear',
    '轻盈省电',
    '高透轻玻璃\n关闭流光与动态封面',
    AppIcons.blur,
    refraction: 0.18,
    transparency: 0.88,
  ),
  balanced(
    'balanced',
    '均衡默认',
    '推荐平衡\n玻璃质感与流光动效',
    AppIcons.glass,
    refraction: kDefaultGlassRefraction,
    transparency: kDefaultGlassTransparency,
  ),
  prism(
    'prism',
    '立体玻璃',
    '更强立体光泽\n完整流光动效',
    AppIcons.sparkle,
    refraction: 0.95,
    transparency: 0.55,
  );

  const _ScenePreset(
    this.id,
    this.title,
    this.subtitle,
    this.icon, {
    required this.refraction,
    required this.transparency,
  });

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;

  /// 这套方案写进 [SkinController.setGlassRefraction] 的值。
  final double refraction;

  /// 这套方案写进 [SkinController.setGlassTransparency] 的值。
  final double transparency;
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
  ///
  /// 用 [CupertinoPageRoute] 而不是 `MaterialPageRoute`：这一页的外观是纯
  /// iOS 的（返回圆钮 + 34dp 大标题 + 色点 + 滑杆），路由动画也该是原生
  /// 的「从右推入 + 左边缘跟手右滑返回」。Material 那条路只有淡入 + 上滑，
  /// 手指从左边划进来什么都不会发生，和整页的手感对不上。
  static Route<void> route({
    SkinController? skin,
    ThemeController? themeController,
    AppState? state,
  }) => CupertinoPageRoute<void>(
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
  // 折射 / 透明度写进全局读口）。这一页绝大多数时候都拿着注入的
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

  /// 一键套用风格方案的序号：连点多个方案或退页时，过期异步直接退出。
  int _sceneSeq = 0;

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

  /// 一键套用风格方案。
  ///
  /// 三种方案只调「液态玻璃的两个参数 + 动效」，绝不碰 themeSource / preset：
  /// 播放页背景与全局主题是两条独立的线。也**不会**再关掉液态玻璃总开关 ——
  /// 取消磨砂/纯色之后关掉它只会让老用户升级后看到一块没有玻璃的底栏。
  Future<void> _applyScene(_ScenePreset scene, SkinController skin) async {
    final seq = ++_sceneSeq;
    HapticFeedback.selectionClick();
    await skin.setGlassRefraction(scene.refraction);
    if (!mounted || seq != _sceneSeq) return;
    await skin.setGlassTransparency(scene.transparency);
    if (!mounted || seq != _sceneSeq) return;
    switch (scene) {
      case _ScenePreset.clear:
        // 轻盈省电 = 轻折射 + 高透明 + 静止动效：最省 GPU 的一档。
        await skin.setAnimatedArt(false);
        if (!mounted || seq != _sceneSeq) return;
        _setMeshStatic(true);
        showToast('已套用轻盈省电方案');
      case _ScenePreset.balanced:
        await skin.setAnimatedArt(true);
        if (!mounted || seq != _sceneSeq) return;
        _setMeshStatic(false);
        showToast('已套用均衡默认方案');
      case _ScenePreset.prism:
        // 立体玻璃 = 高折射 + 适中的通透度 + 动起来。
        await skin.setGlass(true);
        if (!mounted || seq != _sceneSeq) return;
        await skin.setAnimatedArt(true);
        if (!mounted || seq != _sceneSeq) return;
        _setMeshStatic(false);
        showToast('已套用立体玻璃方案');
    }
    if (mounted && seq == _sceneSeq) setState(() {});
  }

  /// 这套方案此刻是否已经生效（三张卡右上角打勾用）。
  bool _sceneActive(_ScenePreset scene, SkinController skin) {
    bool near(double a, double b) => (a - b).abs() < 0.02;
    if (!near(skin.glassRefraction, scene.refraction) ||
        !near(skin.glassTransparency, scene.transparency)) {
      return false;
    }
    return switch (scene) {
      _ScenePreset.clear => !skin.animatedArt && _meshStaticOn,
      _ScenePreset.balanced => skin.animatedArt && !_meshStaticOn,
      _ScenePreset.prism => skin.glass && skin.animatedArt && !_meshStaticOn,
    };
  }

  /// 开/关总开关。
  ///
  /// 真值落在 [AppState.markHiTransGlass]（会落盘 + 通知 Shell 重画），
  /// 全局量 [kGlassHiTrans] 是播放页滑槽材质（[trackGlass]）的同步读口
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
        kCoverSeed,
        kCoverSeed2,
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

    // 同步当前皮肤档位到静态读口，保证本页切「封面取色 / 低调·鲜艳」当帧即生效。
    MeiloSkin.activeStyle = skin.themeStyle;
    MeiloSkin.vividCover =
        skin.themeSource == ThemeSource.cover &&
        skin.coverMood == CoverMood.vivid;
    if (skin.themeSource == ThemeSource.cover && kCoverSeed.value != null) {
      MeiloSkin.activePreset = coverPreset(
        kCoverSeed.value!,
        seed2: kCoverSeed2.value,
      );
    } else if (skin.themeSource == ThemeSource.preset) {
      MeiloSkin.activePreset = skin.preset;
    }

    // 画布与全站同源：纯色风格是一层实色，渐变 / 封面取色风格是一整块渐变。
    // 用 AnimatedContainer 做 600ms 丝滑过渡，切档或后台换歌时整页柔和染色。
    return AnimatedContainer(
      duration: MeiloSkin.accentMorph,
      curve: Curves.easeInOut,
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
                    // 1. 外观与配色 —— 用户进来最先要调的色与深浅。
                    _sectionLabel(dark, tracking, '外观与配色'),
                    _themeCard(dark, tracking, skin, theme),
                    const SizedBox(height: MeiloSkin.gapSection),
                    // 2. 一键质感方案 —— 把「材质与动效」打包好，一眼可比。
                    _sectionLabel(dark, tracking, '一键质感方案'),
                    _sceneStrip(dark, tracking, skin),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Text(
                        '一键搭配玻璃通透感与播放页动效，不影响上方配色',
                        style: MeiloType.caption1(tracking).copyWith(
                          color: MeiloSkin.sub(dark),
                          height: 1.35,
                        ),
                      ),
                    ),
                    const SizedBox(height: MeiloSkin.gapSection),
                    // 3. 底部导航与玻璃质感 —— 预览 + 所有材质/底栏开关。
                    _sectionLabel(dark, tracking, '底部导航与玻璃质感'),
                    _barPreview(dark, tracking, skin),
                    const SizedBox(height: 12),
                    _barCard(dark, tracking, skin),
                    const SizedBox(height: MeiloSkin.gapSection),
                    // 4. 播放页视觉 —— 只管播放页长什么样，与全局配色分开。
                    _sectionLabel(dark, tracking, '播放页视觉'),
                    _playerCard(dark, tracking, skin),
                    const SizedBox(height: MeiloSkin.gapSection),
                    // 5. 细节与切换动效 —— 字距、水波纹与音效等细调。
                    _sectionLabel(dark, tracking, '细节与切换动效'),
                    _detailsAndMotionCard(dark, tracking, skin, theme),
                    const SizedBox(height: MeiloSkin.gapSection),
                    _resetCard(dark, tracking, skin, theme),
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
      // a) 深浅模式（原「主题」）：系统 / 浅色 / 深色。
      IosListRow(
        leading: IosGlyph(AppIcons.theme),
        title: '深浅模式',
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
            showToast('深浅模式：${_modeLabel(mode)}');
          },
        ),
      ),
      // b) 配色方式（原「主题来源」）：固定色板 / 跟随封面。
      IosListRow(
        leading: IosGlyph(AppIcons.theme),
        title: '配色方式',
        trailing: IosPopUpButton<ThemeSource>(
          options: const [ThemeSource.preset, ThemeSource.cover],
          selected: skin.themeSource,
          labelOf: themeSourceLabel,
          onChanged: (source) {
            skin.setThemeSource(source);
            showToast('配色方式：${themeSourceLabel(source)}');
          },
        ),
      ),
      // c) 配色主题：色板缩略图；跟随封面时禁用并提示。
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
      // d) 封面取色浓淡（原「封面取色风格」）：紧跟配色主题，封面相关聚在一起。
      IosListRow(
        leading: IosGlyph(AppIcons.appearance),
        title: '封面取色浓淡',
        subtitle: '仅跟随封面时生效',
        enabled: skin.themeSource == ThemeSource.cover,
        trailing: IosPopUpButton<CoverMood>(
          // 行级 enabled 只挡「点整行」，菜单自带手势，须显式禁用。
          enabled: skin.themeSource == ThemeSource.cover,
          options: const [CoverMood.calm, CoverMood.vivid],
          selected: skin.coverMood,
          labelOf: coverMoodLabel,
          onChanged: (m) {
            skin.setCoverMood(m);
            showToast('封面取色浓淡：${coverMoodLabel(m)}');
          },
        ),
      ),
      // e) 页面底色（原「主题风格」）：纯色 / 渐变。
      IosListRow(
        leading: IosGlyph(AppIcons.theme),
        title: '页面底色',
        trailing: IosPopUpButton<ThemeStyle>(
          options: const [ThemeStyle.solid, ThemeStyle.gradient],
          selected: skin.themeStyle,
          labelOf: themeStyleLabel,
          onChanged: (style) {
            skin.setThemeStyle(style);
            showToast('页面底色：${themeStyleLabel(style)}');
          },
        ),
      ),
      // f) 高亮色跟随封面（原「歌曲动态主题」）。
      IosListRow(
        leading: IosGlyph(AppIcons.equalizer),
        title: '高亮色跟随封面',
        subtitle: '按钮与进度条主色自动跟随歌曲封面变化',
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
      // g) 自定义高亮色（原「强调色」）：动态主题开着时由封面算出来，禁用。
      IosListRow(
        leading: IosGlyph(AppIcons.accent),
        title: '自定义高亮色',
        enabled: !skin.dynamicTheme,
        trailing: Text(
          skin.dynamicTheme
              ? kAccentFollowCover
              : (accentNameOf(skin.accent) ?? '自定义'),
          style: MeiloType.body(tracking).copyWith(color: MeiloSkin.sub(dark)),
        ),
        footer: _accentDots(dark, skin),
      ),
    ],
  );

  /// 细节与切换动效：文字疏密、一键深浅切换、水波纹过渡与同步音效。
  Widget _detailsAndMotionCard(
    bool dark,
    double tracking,
    SkinController skin,
    ThemeController theme,
  ) {
    final Color accent = skin.accentFor(dark);
    return IosPlainList(
      children: [
        // a) 文字间距（从原 _themeCard 搬来，放在本节顶部）。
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
          title: '文字间距',
          subtitle: '调整界面文字的疏密程度',
          trailing: Text(
            skin.letterSpacing == 0
                ? '默认'
                : '+${skin.letterSpacing.toStringAsFixed(1)}',
            style: MeiloType.body(tracking).copyWith(color: MeiloSkin.sub(dark)),
          ),
          footer: Transform.translate(
            offset: const Offset(0, 6),
            child: IosSlider(
              value: skin.letterSpacing,
              max: MeiloType.maxTracking,
              step: _trackingStep,
              onChanged: skin.setLetterSpacing,
            ),
          ),
        ),
        // b) 立即切换深浅（原「浅色 / 深色切换」）。
        IosListRow(
          leading: IosGlyph(AppIcons.theme),
          title: '立即切换深浅',
          subtitle: '触发水波纹过渡效果并切换浅色或深色模式',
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
          title: '切屏水波纹音效',
          subtitle: '切换深浅模式时播放轻柔水声，默认关闭',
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
              title: '切屏音效音量',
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
          title: '体验切换效果',
          subtitle: '进入演示页查看水波纹动效与双音色试听',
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
            // 112dp：顶图标行 17 + 间距 6 + 标题 2 行 ≈ 28 + 间距 4 + 副标
            // 2 行 ≈ 28，加上下 9dp 内距仍留有余量，320dp 窄屏不溢出。
            height: 112,
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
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
                      size: 16,
                      color: active ? accent : MeiloSkin.sub(dark),
                    ),
                    const Spacer(),
                    if (active)
                      Icon(AppIcons.check, size: 13, color: accent)
                    else
                      const SizedBox(width: 13),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  scene.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.footnote(tracking).copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    color: MeiloSkin.text(dark),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  scene.subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.caption1(tracking).copyWith(
                    color: MeiloSkin.sub(dark),
                    height: 1.25,
                  ),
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
  /// 这一块不解释材质，它**就是**材质：下面两块滑块拖到哪儿，这块预览就
  /// 实时变成什么样（折射越强棱带越厚、透明度越高越清透）。底纹跟随当前主题
  /// （[MeiloSkin.card] → [MeiloSkin.page]），上面压三块高对比度专辑色卡 ——
  /// 玻璃得有东西可折射才看得出是玻璃。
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
              // 模拟内容：三块高对比度色卡压在导航胶囊背后。玻璃把它们折成
              // 柔光与棱带 —— 折射强度、透明度都在同一块底纹上一眼可辨。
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
                    _miniPlayer(context, dark, accent, skin),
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

  /// 预览里的迷你播放条：材质与底栏同源（[navGlassShell]），并把当前
  /// 折射 / 透明度直接传进去 —— 拖滑块时这块预览必须同一帧跟着变。
  ///
  /// 全宽（不再写死 226 偏左）：预览里的两块面必须与真机一样铺满可用宽度，
  /// 不然「玻璃在窄条上好不好看」永远看不出问题。
  Widget _miniPlayer(
    BuildContext context,
    bool dark,
    Color accent,
    SkinController skin,
  ) => SizedBox(
    width: double.infinity,
    height: 30,
    child: navGlassShell(
      dark: dark,
      // 现算参数而不是读全局量：外观页在滑块拖动时就地重建，预览跟着手走。
      refraction: skin.glassRefraction,
      transparency: skin.glassTransparency,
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
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double h = c.maxHeight.isFinite ? c.maxHeight : 60;
        final BorderRadius pill = BorderRadius.circular(h / 2);
        return Row(
          children: <Widget>[
            Expanded(
              child: navGlassShell(
                dark: dark,
                refraction: skin.glassRefraction,
                transparency: skin.glassTransparency,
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
                refraction: skin.glassRefraction,
                transparency: skin.glassTransparency,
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

  /// 液态玻璃的两个连续参数 + 两个底栏开关：这一段每一行都直接决定底栏怎么画。
  Widget _barCard(bool dark, double tracking, SkinController skin) {
    void toggleDock(VoidCallback change) {
      HapticFeedback.selectionClick();
      change();
      setState(() {});
    }

    return IosPlainList(
      children: <Widget>[
        // 折射强度：0% = 无透镜/无色散，100% = 最强折射。滑块与上面的
        // `_barPreview` 同一个真值来源，拖动时预览与全 App 底栏一起变。
        IosListRow(
          key: const ValueKey<String>('appearance-glass-refraction'),
          leading: IosGlyph(AppIcons.sparkle),
          title: '玻璃立体光泽',
          subtitle: '越高边缘光感越明显，0% 为纯平雾面',
          // 行尾读数给一个宽度上限并允许淡出：320dp 窄屏 + 2x 字号下，
          // 一个「100%」也撑不出 IosListRow 那一行（百分号是唯一的横向
          // 富余，宁可它淡出，也不要整行被顶出屏幕）。
          trailing: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 64),
            child: Text(
              '${(skin.glassRefraction * 100).round()}%',
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              textAlign: TextAlign.right,
              style: MeiloType.body(
                tracking,
              ).copyWith(color: MeiloSkin.sub(dark)),
            ),
          ),
          footer: Transform.translate(
            offset: const Offset(0, 6),
            child: IosSlider(
              value: skin.glassRefraction,
              min: 0.0,
              max: 1.0,
              step: 0.01,
              onChanged: skin.setGlassRefraction,
            ),
          ),
        ),
        // 透明度：越大越清透、越小越厚实。玻璃的「厚/薄」全部落在这里
        // （frostOpacity + 容器色 + 深色体色压暗三者联动）。
        IosListRow(
          key: const ValueKey<String>('appearance-glass-transparency'),
          leading: IosGlyph(AppIcons.blur),
          title: '玻璃通透度',
          subtitle: '越高越透出背景，越低越厚实护眼',
          trailing: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 64),
            child: Text(
              '${(skin.glassTransparency * 100).round()}%',
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              textAlign: TextAlign.right,
              style: MeiloType.body(
                tracking,
              ).copyWith(color: MeiloSkin.sub(dark)),
            ),
          ),
          footer: Transform.translate(
            offset: const Offset(0, 6),
            child: IosSlider(
              value: skin.glassTransparency,
              min: 0.0,
              max: 1.0,
              step: 0.01,
              onChanged: skin.setGlassTransparency,
            ),
          ),
        ),
        // c) 播放页进度条高透玻璃（从 _interfaceCard 搬来，保持原逻辑）。
        IosListRow(
          key: const ValueKey<String>('appearance-liquid-glass-row'),
          leading: IosGlyph(AppIcons.glass),
          title: '播放页进度条高透玻璃',
          subtitle: '开启后播放页进度条与音量条使用清透玻璃质感',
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
        // d) 滑动时自动收起底栏。
        IosListRow(
          key: const ValueKey<String>('appearance-dock-auto-collapse'),
          leading: IosGlyph(AppIcons.dock),
          title: '滑动时自动收起底栏',
          subtitle: '向下滑动列表时自动收拢底栏，视野更开阔',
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
          title: '显示底栏文字',
          subtitle: '关闭后仅保留图标，界面更简洁',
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

  /// 播放页设置：与全局主题彻底分开，只控制播放页自己的背景。
  Widget _playerCard(bool dark, double tracking, SkinController skin) =>
      IosPlainList(
        children: [
          IosListRow(
            leading: IosGlyph(AppIcons.playback),
            title: '播放页背景',
            subtitle: '独立控制播放页底图，不影响其他页面',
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
          // 静态背景（从 _interfaceCard 搬来，紧跟播放页背景，保持原逻辑）。
          IosListRow(
            key: const ValueKey<String>('appearance-mesh-static'),
            leading: IosGlyph(AppIcons.equalizer),
            title: '静态背景（省电）',
            subtitle: '暂停流光背景流动，更省电且不晃眼',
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
          // 封面边缘光晕（原「封面环境光」）。
          IosListRow(
            key: const ValueKey<String>('appearance-ambient-breath'),
            leading: IosGlyph(AppIcons.blur),
            title: '封面边缘光晕',
            subtitle: '播放页四周呈现柔和的封面色光晕，关闭更省电',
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
            subtitle: '专辑、歌手与播放页封面缓慢呼吸，关闭更省电',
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
            title: '全屏大封面',
            subtitle: '播放页顶部铺满 3:4 封面并与背景自然融合',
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

  Widget _resetCard(
    bool dark,
    double tracking,
    SkinController skin,
    ThemeController theme,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      IosPlainList(
        children: [
          Semantics(
            button: true,
            child: Pressable(
              onTap: () {
                HapticFeedback.selectionClick();
                skin.reset();
                // 「恢复默认」必须把不在 SkinController 里的那几个开关也拉回
                // 出厂值：深浅模式（ThemeController 默认 ThemeMode.system）、
                // 液态玻璃总开关（落 AppState + 全局读口）、动态背景静止模式、
                // 封面环境光。漏掉任何一个，用户点完「恢复默认」看到的还是
                // 一块纯色底栏，只会觉得这个按钮是假的。
                theme.setThemeMode(ThemeMode.system);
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
                  '恢复外观默认设置',
                  style: MeiloType.body(tracking).copyWith(
                    fontWeight: FontWeight.w600,
                    color: MeiloSkin.destructive(dark),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      const IosFooterText(
        '仅重置外观、材质与动效，不影响账号、歌单与播放设置。',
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
