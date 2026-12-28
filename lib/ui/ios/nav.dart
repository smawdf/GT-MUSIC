/// iOS 大标题 + 折叠顶栏。
///
/// 出处：MeiloX 的 IosPinnedListPage.kt:212-256（toolbar 62dp 内容高 + 折叠时
/// 中心标题淡入 + 底部 1dp 发丝线）。shelf.dart 里那版是这一份的手抄本，
/// 抽到这里以后两个页面共用同一套数学，改一处两边一起变。
///
/// 三条规矩：
/// 1. 顶栏永远是 pinned 的 62dp 高（不含状态栏），页面内容从它下面开始滚。
/// 2. 折叠进度 p 从 0 到 1 只走 [IosKit.collapseDistance] 那 56dp —— 再长就
///    会一边滚一边看标题，像没睡醒。
/// 3. 真毛玻璃只在 `p > 0.02` 时才建：静止态不付离屏缓冲的开销，滚动后
///    底衬叠一层随 p 增大的高斯模糊 + 半透明页色，正文被干净地遮住。
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassQuality;

import '../../core/meilo_skin.dart';
import '../../core/meilo_type.dart';
import '../../core/motion.dart';
import '../../core/nav_glass_shell.dart';
import '../../core/skin_controller.dart';
import '../pressable.dart';
import 'app_icons.dart';
import 'kit.dart';

/// 折叠进度源：把 ScrollController 的偏移换算成 0..1，只在跳变超过阈值时通知。
///
/// 阈值 0.004 是 shelf.dart 里调出来的数：滚动时每帧 offset 变化常常只有
/// 0.3dp 的量级，不设阈值会让整页每帧重建一次（顶栏里有 blur，代价不小）。
class IosCollapseTracker extends ChangeNotifier {
  IosCollapseTracker({this.distance = IosKit.collapseDistance});

  /// 走完 0..1 需要的滚动距离。
  final double distance;

  ScrollController? _scroll;
  double _value = 0;

  /// 当前折叠进度，0 = 完全展开，1 = 完全折叠。
  double get value => _value;

  /// 挂到滚动控制器上；重复调用会先解绑旧的。
  void bind(ScrollController controller) {
    if (identical(_scroll, controller)) return;
    _scroll?.removeListener(_sync);
    _scroll = controller..addListener(_sync);
    _sync();
  }

  void _sync() {
    final scroll = _scroll;
    if (scroll == null || !scroll.hasClients) return;
    final p = (scroll.offset / distance).clamp(0.0, 1.0);
    if ((_value - p).abs() <= 0.004) return;
    _value = p;
    notifyListeners();
  }

  @override
  void dispose() {
    _scroll?.removeListener(_sync);
    super.dispose();
  }
}

/// iOS 26 柔边滚动顶栏遮罩（Scroll Edge Effect）。
///
/// 替代旧版「硬矩形实底 + 底部 0.5dp 发丝分割线」：
/// - 静止态（`progress <= 0.005`）：不挂 `ShaderMask` / `BackdropFilter`，零离屏开销；
/// - 滚动态：复用单一静态 `_blur18` 滤镜（不随滚动重建管线）+ 半透明页色底衬，
///   外层通过 [ShaderMask]（`BlendMode.dstIn`）从顶向下平滑羽化至完全透明，
///   卡片向上滑过顶栏时自然虚化淡出，视觉上没有硬切的底边与分割线；
/// - 系统高对比度下退回无模糊的渐隐可读底衬，保证无障碍清晰度。
class IosScrollEdgeBackdrop extends StatelessWidget {
  const IosScrollEdgeBackdrop({
    super.key,
    required this.progress,
    required this.color,
    required this.dark,
    this.maxTint,
    this.blurAlphaScale = 1.0,
    this.featherStart = 0.52,
    this.featherMid = 0.80,
    this.surfaceKey,
    this.blurSigma,
  });

  final double progress;
  final Color color;
  final bool dark;

  /// 叠在模糊上的最大不透明度；null 时亮色 0.68 / 暗色 0.72。
  final double? maxTint;

  /// 模糊层整体透明度系数，便于详情页等场景按需收敛。
  final double blurAlphaScale;

  /// 羽化起始与中段停止点（0..1，沿竖向从顶到底）。
  final double featherStart;
  final double featherMid;

  /// 可选挂在内层半透明底衬上的 Key（位于 `BackdropFilter` 之内）。
  final Key? surfaceKey;

  /// 覆盖默认模糊 sigma；队列吸顶栏的像素级测试要求 18。默认仍走共享的
  /// sigma 10 静态滤镜，避免全站滚动重新付出三倍采样成本。
  final double? blurSigma;

  /// 固定 10dp 滤镜：全站共用一条静态模糊管线，滚动零重建、零抖动。
  /// sigma 从 18 降到 10，模糊像素采样量降约 3 倍；tileMode.clamp 防止
  /// 边缘扩采样（否则边缘会被重复采样，滚动时额外开销明显）。
  static final ui.ImageFilter _blur10 = ui.ImageFilter.blur(
    sigmaX: 10,
    sigmaY: 10,
    tileMode: ui.TileMode.clamp,
  );

  /// 默认羽化参数下复用的静态渐变（shaderCallback 每帧都会调用，不能在里面
  /// 反复 new LinearGradient）。非默认 featherStart/featherMid 才现算。
  static const LinearGradient _defaultFeatherGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: <Color>[
      Colors.white,
      Color(0xF2FFFFFF),
      Color(0x66FFFFFF),
      Colors.transparent,
    ],
    stops: <double>[0.0, 0.52, 0.80, 1.0],
  );

  static const double defaultMaxTintLight = 0.58;
  static const double defaultMaxTintDark = 0.64;

  @override
  Widget build(BuildContext context) {
    final p = progress.clamp(0.0, 1.0);
    if (p <= 0.005) {
      return ColoredBox(color: color.withValues(alpha: 0.0));
    }

    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final cap = maxTint ?? (dark ? defaultMaxTintDark : defaultMaxTintLight);
    final tint = (cap * (p * 1.25).clamp(0.0, 1.0)).clamp(0.0, 0.96);

    if (highContrast) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              color.withValues(alpha: (0.94 * p).clamp(0.0, 0.96)),
              color.withValues(alpha: (0.86 * p).clamp(0.0, 0.92)),
              color.withValues(alpha: 0.0),
            ],
            stops: <double>[0.0, featherStart, 1.0],
          ),
        ),
      );
    }

    final double layerAlpha = (p * blurAlphaScale).clamp(0.0, 1.0);

    // 直接在 BackdropFilter 的 saveLayer 内用 dstIn 前景画笔羽化（与
    // playlist_header.dart 同解）：外包 ShaderMask 会先建空白离屏层，导致
    // BackdropFilter 采不到背后滚动内容而完全失效。
    final ui.ImageFilter filter = blurSigma == null
        ? _blur10
        : ui.ImageFilter.blur(
            sigmaX: blurSigma!,
            sigmaY: blurSigma!,
          );

    final LinearGradient featherGradient;
    if (layerAlpha >= 0.995 &&
        featherStart == 0.52 &&
        featherMid == 0.80) {
      // 稳态 + 默认羽化：零分配复用静态渐变。
      featherGradient = _defaultFeatherGradient;
    } else {
      featherGradient = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          Colors.white.withValues(alpha: 1.0 * layerAlpha),
          Colors.white.withValues(alpha: (0xF2 / 255.0) * layerAlpha),
          Colors.white.withValues(alpha: (0x66 / 255.0) * layerAlpha),
          Colors.transparent,
        ],
        stops: <double>[0.0, featherStart, featherMid, 1.0],
      );
    }

    return ClipRect(
      child: BackdropFilter(
        filter: filter,
        child: CustomPaint(
          foregroundPainter: _ScrollEdgeMask(featherGradient),
          child: ColoredBox(
            key: surfaceKey,
            color: color.withValues(alpha: tint),
          ),
        ),
      ),
    );
  }
}

/// 在 [BackdropFilter] 内部执行 `BlendMode.dstIn` 渐隐羽化，避免外层
/// `ShaderMask` 截断背景采样。
class _ScrollEdgeMask extends CustomPainter {
  const _ScrollEdgeMask(this.gradient);

  final LinearGradient gradient;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = gradient.createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_ScrollEdgeMask oldDelegate) =>
      gradient != oldDelegate.gradient;
}

/// 顶栏本体：iOS 26 柔边滚动渐隐遮罩 + 居中小标题。
class IosTopBar extends StatelessWidget {
  const IosTopBar({
    super.key,
    required this.progress,
    this.title,
    this.leading,
    this.actions = const <Widget>[],
    this.dark,
    this.backgroundColor,
    this.includeStatusBar = false,
    this.softEdgeExtend = 16.0,
  });

  /// 折叠进度 0..1。
  final double progress;

  /// 折叠后出现在中间的标题；null 就不画（比如搜索页顶栏只有一条搜索框）。
  final String? title;

  final Widget? leading;
  final List<Widget> actions;
  final bool? dark;

  /// 顶栏底衬的基准色。默认 [MeiloSkin.pageTop]：纯色风格下它**恒等于**
  /// [MeiloSkin.page]（行为不变），渐变风格下则取渐变顶端那一帧 —— 顶栏遮罩
  /// 落在页面最上沿，必须与画布那一处同色，否则一滚就露出比背景深/浅一档的
  /// 横带（全站渐变模式下的「顶栏色带接缝」）。
  final Color? backgroundColor;

  /// 是否把状态栏那一段也算进顶栏。
  ///
  /// 首页 / 发现页把顶栏直接挂在 `Stack` 的 `top: 0` 上（不是 sliver 头），
  /// 置真后总高度 = `MediaQuery.paddingOf(context).top + toolbarContent`，
  /// 柔边遮罩一直铺到 `y = 0`，内部控件下移 `safeTop`。
  final bool includeStatusBar;

  /// 柔边羽化层向顶栏下方额外延伸的距离（dp）。
  ///
  /// 浮层顶栏默认向下延出 16dp 做无边界渐隐过渡；pinned sliver 头传入 0，
  /// 避免绘制越出 sliver 边界。
  final double softEdgeExtend;

  /// 标题开始淡入的进度；0.48 之前一律透明，等大标题彻底淡出后才进场。
  static const double _titleFrom = 0.48;

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? iosIsDark(context);
    final p = progress.clamp(0.0, 1.0);
    final titleAlpha = ((p - _titleFrom) / (1 - _titleFrom)).clamp(0.0, 1.0);
    final tracking = iosTracking(context);
    final reduced = Motion.reduced(context);
    final hasTitle = (title ?? '').isNotEmpty;
    final canvas = backgroundColor ?? MeiloSkin.pageTop(isDark);
    // 状态栏那一段（见 [includeStatusBar]）：底衬铺到 y = 0，控件整体下移。
    final double safeTop = includeStatusBar
        ? MediaQuery.paddingOf(context).top
        : 0.0;

    final double leadingReserve =
        leading != null ? IosKit.rowInset + 56.0 : IosKit.rowInset;
    final double actionsReserve = actions.isNotEmpty
        ? IosKit.rowInset + actions.length * 44.0 + 12.0
        : IosKit.rowInset;
    // 左右取对称避让宽度：既保持标题相对整栏严格居中，又防止长标题压住返回或操作按钮。
    final double titleSidePad = math
        .max(leadingReserve, actionsReserve)
        .clamp(IosKit.rowInset, 120.0);

    final Widget bar = Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          bottom: -softEdgeExtend,
          child: IgnorePointer(
            child: IosScrollEdgeBackdrop(
              progress: p,
              color: canvas,
              dark: isDark,
            ),
          ),
        ),
        Positioned.fill(
          child: Padding(
            padding: EdgeInsets.only(top: safeTop),
            // iOS 26 UINavigationBar：内联标题相对整条栏真正居中，不受
            // leading / actions 宽度影响；控件层叠在标题之上，互不挤压。
            child: Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                // 未折叠时绝不把标题挂到树上：否则静止态的大标题与这里的
                // 折叠标题同时存在，find.text('首页') 一类断言会 findsNWidgets。
                if (titleAlpha > 0.02 && hasTitle)
                  Positioned.fill(
                    child: Center(
                      child: Padding(
                        // 横向留出与左右按钮对称的碰撞余量，长标题在撞上按钮前省略。
                        padding: EdgeInsets.symmetric(
                          horizontal: titleSidePad,
                        ),
                        child: Opacity(
                          opacity: titleAlpha,
                          child: Transform.scale(
                            scale: reduced ? 1.0 : (0.92 + 0.08 * p),
                            child: Text(
                              title!,
                              maxLines: 1,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: MeiloType.headline(tracking)
                                  .copyWith(color: MeiloSkin.text(isDark)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Row(
                  children: [
                    SizedBox(width: IosKit.rowInset),
                    ?leading,
                    const Spacer(),
                    if (actions.isNotEmpty) ...actions,
                    SizedBox(width: IosKit.rowInset),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );

    final Widget sized = SizedBox(
      height: IosKit.toolbarContent + safeTop,
      child: bar,
    );
    if (leading == null && actions.isEmpty) {
      return IgnorePointer(child: sized);
    }
    return sized;
  }
}

/// iOS 26 顶栏悬浮液态玻璃按钮（胶囊或正圆），与底部 Dock 共用 [navGlassShell]。
///
/// - 静止态呈现真实折射 / 高光描边（跟随外观设置里的折射与透明度）；
/// - 按下时瞬时缩至 0.94 并触发 `navGlassPress` 光学增厚提亮；
/// - 减少动态效果下关闭缩放动画，高对比度下由 [navGlassShell] 自动切回实心胶囊。
class IosGlassPillButton extends StatelessWidget {
  const IosGlassPillButton({
    super.key,
    required this.child,
    this.onTap,
    this.semanticLabel,
    this.dark,
    this.width,
    this.height = 38,
    this.padding = const EdgeInsets.symmetric(horizontal: 12),
    this.haptic = true,
    this.quality = GlassQuality.premium,
  });

  final Widget child;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final bool? dark;
  final double? width;
  final double height;
  final EdgeInsetsGeometry padding;
  final bool haptic;
  final GlassQuality quality;

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? iosIsDark(context);
    final reduced = Motion.reduced(context);
    final skin = SkinScope.maybeOf(context);
    final radius = BorderRadius.circular(height / 2);

    final Widget interactive = Pressable(
      onTap: onTap == null
          ? null
          : () {
              if (haptic) HapticFeedback.selectionClick();
              onTap!();
            },
      builder: (context, pressed) {
        final double targetScale = pressed && !reduced ? 0.94 : 1.0;
        final Widget shell = navGlassShell(
          dark: isDark,
          refraction: skin?.glassRefraction,
          transparency: skin?.glassTransparency,
          radius: radius,
          width: width,
          height: height,
          // 默认 premium：顶栏按钮与底部 Dock / 迷你条 / 搜索浮层共用同一枚
          // navGlassShell，静止态走一致的 iOS 26 透镜折射与高光描边。
          quality: quality,
          press: pressed ? 1.0 : 0.0,
          child: Padding(
            padding: width != null ? EdgeInsets.zero : padding,
            child: Center(widthFactor: width != null ? null : 1.0, child: child),
          ),
        );
        return AnimatedScale(
          scale: targetScale,
          duration: Motion.of(context, const Duration(milliseconds: 160)),
          curve: const Cubic(0.22, 1.08, 0.36, 1.0),
          child: shell,
        );
      },
    );

    final Widget button = semanticLabel == null
        ? interactive
        : Tooltip(
            message: semanticLabel!,
            excludeFromSemantics: true,
            child: Semantics(
              button: true,
              label: semanticLabel,
              excludeSemantics: true,
              child: interactive,
            ),
          );
    // 顶栏小按钮彼此独立重绘：滚动时一个按钮的按压状态变化不会连带
    // 重绘整条顶栏上的其余按钮。
    return RepaintBoundary(child: button);
  }
}

/// iOS 26 悬浮液态玻璃返回键：无标题时为正圆玻璃钮，带父级标题时为玻璃胶囊 `‹ 资料库`。
class IosBackButton extends StatelessWidget {
  const IosBackButton({super.key, this.label, this.onPressed, this.color});

  /// 可选父级标题（如 `'资料库'`）；为空时只画一个 `<`。
  final String? label;
  final VoidCallback? onPressed;

  /// 覆盖前景色（少数深色取色页需要纯白）；默认品牌强调色。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final accent = color ?? MeiloSkin.musicBrandAccent(context);
    final text = (label ?? '').trim();
    final bool compact = text.isEmpty;
    return SizedBox(
      height: IosKit.toolbarContent,
      child: Center(
        widthFactor: 1.0,
        child: IosGlassPillButton(
          semanticLabel: compact ? '返回' : '返回$text',
          onTap: onPressed,
          width: compact ? 38 : null,
          height: 38,
          padding: const EdgeInsets.fromLTRB(9, 0, 12, 0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(AppIcons.backIos, size: 17, color: accent),
              if (!compact) ...<Widget>[
                const SizedBox(width: 3),
                Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.body(iosTracking(context))
                      .copyWith(color: accent, fontWeight: FontWeight.w600),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 音乐库二级页的紧凑搜索框（Apple Music 风格 36dp 胶囊）。
///
/// - 底：`segmentTrack` 的 subtle 填充，没有描边；
/// - 左：搜索图标；右：有字才出现的清空键；
/// - 聚焦时右侧平滑展开「取消」，点它清空 + 收键盘 + 回调 [onCancel]。
class IosCompactSearchField extends StatefulWidget {
  const IosCompactSearchField({
    super.key,
    required this.controller,
    this.focusNode,
    this.placeholder = '搜索',
    this.dark,
    this.onChanged,
    this.onCancel,
    this.textFieldKey,
    this.clearKey,
    this.showCancel = true,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String placeholder;
  final bool? dark;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onCancel;

  /// 输入框 / 清空键各自的 Key：老测试与自动化入口继续按原 key 找人。
  final Key? textFieldKey;
  final Key? clearKey;

  /// 是否显示聚焦「取消」；少数场景（如搜索页内嵌）可关掉。
  final bool showCancel;

  @override
  State<IosCompactSearchField> createState() => _IosCompactSearchFieldState();
}

class _IosCompactSearchFieldState extends State<IosCompactSearchField>
    with SingleTickerProviderStateMixin {
  FocusNode? _ownedFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownedFocus ??= FocusNode());

  static const double _height = 36;

  bool get _showCancel => widget.showCancel && _focus.hasFocus;

  late final AnimationController _cancelCtl = AnimationController(
    vsync: this,
    duration: Motion.fast,
    value: _showCancel ? 1.0 : 0.0,
  );

  void _syncCancel() {
    final target = _showCancel ? 1.0 : 0.0;
    if (Motion.reduced(context)) {
      _cancelCtl.stop();
      _cancelCtl.value = target;
      return;
    }
    if ((_cancelCtl.value - target).abs() < 0.001) return;
    if (target > 0.5) {
      _cancelCtl.forward();
    } else {
      _cancelCtl.reverse();
    }
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(_sync);
    widget.controller.addListener(_sync);
  }

  @override
  void didUpdateWidget(covariant IosCompactSearchField old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_sync);
      widget.controller.addListener(_sync);
    }
    if (old.focusNode != widget.focusNode) {
      old.focusNode?.removeListener(_sync);
      if (_ownedFocus != null) _ownedFocus!.removeListener(_sync);
      _focus.addListener(_sync);
    }
    _syncCancel();
  }

  @override
  void dispose() {
    _cancelCtl.dispose();
    widget.controller.removeListener(_sync);
    _ownedFocus?.removeListener(_sync);
    widget.focusNode?.removeListener(_sync);
    _ownedFocus?.dispose();
    super.dispose();
  }

  void _sync() {
    if (!mounted) return;
    _syncCancel();
    setState(() {});
  }

  void _cancel() {
    widget.controller.clear();
    _focus.unfocus();
    widget.onCancel?.call();
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark ?? iosIsDark(context);
    final tracking = iosTracking(context);
    final accent = MeiloSkin.musicBrandAccent(context);
    final showCancel = widget.showCancel && _focus.hasFocus;
    final hasText = widget.controller.text.isNotEmpty;
    return Row(
      children: <Widget>[
        Expanded(
          child: Container(
            height: _height,
            decoration: BoxDecoration(
              color: MeiloSkin.segmentTrack(dark),
              borderRadius: BorderRadius.circular(_height / 2),
            ),
            child: Row(
              children: <Widget>[
                const SizedBox(width: 11),
                Icon(AppIcons.search, size: 15, color: MeiloSkin.faint(dark)),
                const SizedBox(width: 6),
                Expanded(
                  child: CupertinoTextField(
                    key: widget.textFieldKey,
                    controller: widget.controller,
                    focusNode: _focus,
                    padding: EdgeInsets.zero,
                    decoration: null,
                    cursorColor: accent,
                    style: MeiloType.body(tracking)
                        .copyWith(color: MeiloSkin.text(dark)),
                    placeholder: widget.placeholder,
                    placeholderStyle: MeiloType.body(tracking)
                        .copyWith(color: MeiloSkin.faint(dark)),
                    textInputAction: TextInputAction.search,
                    onChanged: widget.onChanged,
                  ),
                ),
                if (hasText)
                  GestureDetector(
                    key: widget.clearKey,
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      widget.controller.clear();
                      widget.onChanged?.call('');
                    },
                    child: SizedBox(
                      height: _height,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Icon(
                            AppIcons.clearCircled,
                            size: 16,
                            color: MeiloSkin.faint(dark),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  const SizedBox(width: 11),
              ],
            ),
          ),
        ),
        // 「取消」宽度与透明度由同一控制器同步收放，收起时先平滑淡出缩回再卸载。
        AnimatedBuilder(
          animation: _cancelCtl,
          builder: (context, _) {
            final t = Curves.easeOut.transform(_cancelCtl.value.clamp(0.0, 1.0));
            if (!showCancel && t <= 0.001) {
              return const SizedBox.shrink();
            }
            return IgnorePointer(
              ignoring: !showCancel,
              child: ClipRect(
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: t,
                  child: Opacity(
                    opacity: t,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _cancel,
                      child: SizedBox(
                        height: _height,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: Text(
                              '取消',
                              style: MeiloType.body(tracking).copyWith(
                                color: accent,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// 音乐库二级页的「播放 / 随机播放」双按钮。
///
/// Apple Music 口径：等宽、44dp 高、12dp 圆角、浅底（[MeiloSkin.fill]）+
/// 品牌红图标与文字，没有生硬的外框线。
class IosPlayShuffleButtons extends StatelessWidget {
  const IosPlayShuffleButtons({
    super.key,
    required this.onPlay,
    required this.onShuffle,
    this.playKey,
    this.shuffleKey,
    this.playLabel = '播放',
    this.shuffleLabel = '随机播放',
  });

  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;
  final Key? playKey;
  final Key? shuffleKey;
  final String playLabel;
  final String shuffleLabel;

  static const double height = 44;
  static const double radius = 12;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    return Row(
      children: <Widget>[
        Expanded(
          child: _Action(
            key: playKey,
            label: playLabel,
            icon: AppIcons.play,
            onTap: onPlay,
            dark: dark,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _Action(
            key: shuffleKey,
            label: shuffleLabel,
            icon: AppIcons.shuffle,
            onTap: onShuffle,
            dark: dark,
          ),
        ),
      ],
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    required this.dark,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final accent = MeiloSkin.musicBrandAccent(context);
    final enabled = onTap != null;
    final ink = enabled ? accent : MeiloSkin.faint(dark);
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: IosPlayShuffleButtons.height,
          decoration: BoxDecoration(
            color: MeiloSkin.fill(dark),
            borderRadius: BorderRadius.circular(IosPlayShuffleButtons.radius),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: 18, color: ink),
              const SizedBox(width: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeiloType.style(
                  size: 15,
                  weight: FontWeight.w600,
                  tracking: iosTracking(context),
                  color: ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 把 [IosTopBar] 装成 pinned 的 sliver。
class IosTopBarDelegate extends SliverPersistentHeaderDelegate {
  const IosTopBarDelegate({
    required this.progress,
    this.title,
    this.leading,
    this.actions = const <Widget>[],
    this.dark,
    this.backgroundColor,
    this.includeStatusBar = false,
    this.statusBarInset = 0,
  });

  final ValueListenable<double> progress;
  final String? title;
  final Widget? leading;
  final List<Widget> actions;
  final bool? dark;

  /// 透传给 [IosTopBar.backgroundColor]（默认 [MeiloSkin.pageTop]）。
  final Color? backgroundColor;

  /// 与 [IosTopBar.includeStatusBar] 同义。
  ///
  /// sliver 头的 `minExtent` / `maxExtent` 拿不到 `BuildContext`，所以这一档
  /// 还要调用方把状态栏高度按 [statusBarInset] 传进来（默认 0：等同于旧行为）。
  final bool includeStatusBar;

  /// 状态栏高度（`MediaQuery.paddingOf(context).top`）；仅当
  /// [includeStatusBar] 为真时参与 extent 计算。
  final double statusBarInset;

  @override
  double get minExtent =>
      IosKit.toolbarContent + (includeStatusBar ? statusBarInset : 0.0);

  @override
  double get maxExtent => minExtent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    return ValueListenableBuilder<double>(
      valueListenable: progress,
      builder: (context, value, _) => IosTopBar(
        progress: value,
        title: title,
        leading: leading,
        actions: actions,
        dark: dark,
        backgroundColor: backgroundColor,
        includeStatusBar: includeStatusBar,
        softEdgeExtend: 0.0,
      ),
    );
  }

  @override
  bool shouldRebuild(covariant IosTopBarDelegate old) =>
      old.progress != progress ||
      old.title != title ||
      old.dark != dark ||
      old.backgroundColor != backgroundColor ||
      old.includeStatusBar != includeStatusBar ||
      old.statusBarInset != statusBarInset ||
      old.leading != leading ||
      old.actions.length != actions.length;
}

/// 页面顶端那个大标题（AM「资料库」那种 34sp 粗体）。
class IosLargeTitle extends StatelessWidget {
  const IosLargeTitle(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final style = MeiloType.largeTitle(iosTracking(context));
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        IosKit.rowInset,
        10,
        IosKit.rowInset,
        MeiloSkin.gapTight,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: style.copyWith(color: MeiloSkin.text(dark)),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// 随折叠进度平滑淡出的大标题。
///
/// 二级页同时挂着「页面里的大标题」与 [IosTopBar] 的居中标题时，交接段
/// （p ≈ 0.35–0.7）会看到两个同名标题叠在一起。这个组件把「大标题跟着
/// `collapse` 淡出」收成唯一实现：p=0 全显，p ≈ 0.69 归零，之后由顶栏接手。
///
/// 旧调用点（听书搜索 / 音乐搜索 / 音乐库）各自手写了一个
/// `ValueListenableBuilder + Opacity(1 - p * 1.45)`，数值完全一致；这里把它
/// 抽出来，后续页面只传进度源，不必再抄一遍常数。
class IosFadingLargeTitle extends StatelessWidget {
  const IosFadingLargeTitle(
    this.title, {
    super.key,
    required this.collapse,
    this.trailing,
    this.fadeFactor = 1.45,
    this.hideGestureFrom = 0.45,
    this.titleKey,
  });

  final String title;

  /// 折叠进度源（0 = 展开，1 = 完全折叠），一般就是页面的 scroll tracker。
  final ValueListenable<double> collapse;

  /// 大标题右侧的附属控件（与 [IosLargeTitle.trailing] 同义）。
  final Widget? trailing;

  /// 淡出斜率。默认 1.45：p ≈ 0.69 时 `opacity` 归零，交接点落在顶栏
  /// 居中标题开始清晰的 0.35 之后，两段不会同时抢眼。
  final double fadeFactor;

  /// 超过这个折叠进度就摘掉手势：剩下的残影不该继续吃掉点击。
  final double hideGestureFrom;

  /// 内层 [IosLargeTitle] 的 Key（自动化脚本 / 单测按它找人）。
  final Key? titleKey;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: collapse,
      builder: (BuildContext context, double value, Widget? child) {
        final double p = value.clamp(0.0, 1.0);
        return Opacity(
          opacity: (1.0 - p * fadeFactor).clamp(0.0, 1.0),
          child: IgnorePointer(ignoring: p > hideGestureFrom, child: child),
        );
      },
      // 大标题本身不随进度重建：只有外面那层 Opacity 在变。
      child: IosLargeTitle(title, key: titleKey, trailing: trailing),
    );
  }
}
