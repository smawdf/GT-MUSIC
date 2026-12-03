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

import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/meilo_skin.dart';
import '../../core/meilo_type.dart';
import '../../core/motion.dart';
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

/// 顶栏本体：一条 tint 渐显的底 + 居中小标题。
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
  /// 此时 `SizedBox(height: toolbarContent)` 只从状态栏底下开始 —— 状态栏
  /// 那 24-59dp 是**没有底衬**的：渐变主题下顶栏下面压着正文、滚动时正文
  /// 从状态栏底下穿过去，看起来就是「顶栏是浮的一条」。
  ///
  /// 置真后：总高度 = `MediaQuery.paddingOf(context).top + toolbarContent`，
  /// 底衬（含模糊与发丝线）铺满整块、一直延伸到 `y = 0`，只有内部那行控件
  /// 下移 `safeTop`。
  final bool includeStatusBar;

  /// 叠在模糊上的页色最大不透明度（Apple 大标题栏的 0.82）。
  static const double _maxTint = 0.82;

  /// 标题开始淡入的进度；0.35 之前一律透明。
  static const double _titleFrom = 0.35;

  /// 顶栏毛玻璃的**固定**滤镜。
  ///
  /// 过去每滚 1px 就新建一条 `ImageFilter.blur(sigmaX: 18 * p, …)`：sigma 每帧
  /// 都是新值，Impeller 只能每帧重建整条模糊管线，滚动时逐像素重算。改成
  /// 一条静态滤镜 + 外层 [Opacity] 渐显，管线只建一次、零抖动。
  static final ui.ImageFilter _blur18 = ui.ImageFilter.blur(
    sigmaX: 18,
    sigmaY: 18,
  );

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? iosIsDark(context);
    final p = progress.clamp(0.0, 1.0);
    final tint = _maxTint * (p * 1.6).clamp(0.0, 1.0);
    final titleAlpha = ((p - _titleFrom) / (1 - _titleFrom)).clamp(0.0, 1.0);
    final tracking = iosTracking(context);
    final hasTitle = (title ?? '').isNotEmpty;
    final canvas = backgroundColor ?? MeiloSkin.pageTop(isDark);
    // 状态栏那一段（见 [includeStatusBar]）：底衬铺到 y = 0，控件整体下移。
    final double safeTop = includeStatusBar
        ? MediaQuery.paddingOf(context).top
        : 0.0;

    // 静止态不建 BackdropFilter（零离屏开销）；滚起来才是真毛玻璃。
    //
    // 滤镜常量固定为 18，渐显全部交给外层 [Opacity] —— 原来 sigma 跟着 p
    // 每帧变，等于每滚 1px 重新分配/重建一次模糊管线（Issue #2 的滚动杀手）。
    Widget background = ColoredBox(color: canvas.withValues(alpha: tint));
    if (p > 0.005) {
      background = ClipRect(
        child: Opacity(
          opacity: p,
          child: BackdropFilter(filter: _blur18, child: background),
        ),
      );
    }

    final Widget bar = Stack(
      children: [
        Positioned.fill(child: background),
        if (p > 0.01)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SizedBox(
              height: IosKit.hairline,
              child: ColoredBox(
                color: MeiloSkin.hairline(isDark).withValues(alpha: p),
              ),
            ),
          ),
        Positioned.fill(
          child: Padding(
            padding: EdgeInsets.only(top: safeTop),
            child: Row(
              children: [
                SizedBox(width: IosKit.rowInset),
                ?leading,
                Expanded(
                  // 未折叠时绝不把标题挂到树上：否则静止态的大标题与这里的
                  // 折叠标题同时存在，find.text('首页') 一类断言会 findsNWidgets。
                  child: titleAlpha > 0.02 && hasTitle
                      ? Opacity(
                          opacity: titleAlpha,
                          child: Transform.scale(
                            scale: 0.92 + 0.08 * p,
                            child: Text(
                              title!,
                              maxLines: 1,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: MeiloType.headline(tracking)
                                  .copyWith(color: MeiloSkin.text(isDark)),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                if (actions.isEmpty)
                  const SizedBox(width: IosKit.rowInset)
                else ...[
                  ...actions,
                  const SizedBox(width: IosKit.rowInset),
                ],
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

/// Apple Music iOS 的品牌红返回键：`‹ 资料库`。
///
/// 二级页统一用它替换 Material 的 [IconButton]：
/// - 字形与父级标题一律走 [MeiloSkin.musicBrandAccent]（默认 Apple Music 绯红）；
/// - 点击区只有字形 + 标题那一条（高度铺满 62dp 顶栏，方便点中），
///   不像 44dp 圆钮那样把标题往右顶出一大截。
class IosBackButton extends StatelessWidget {
  const IosBackButton({super.key, this.label, this.onPressed, this.color});

  /// 可选父级标题（如 `'资料库'`）；为空时只画一个 `<`。
  final String? label;
  final VoidCallback? onPressed;

  /// 覆盖品牌色（少数深色取色页需要纯白）；默认品牌红。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final accent = color ?? MeiloSkin.musicBrandAccent(context);
    final text = (label ?? '').trim();
    return Semantics(
      button: true,
      label: text.isEmpty ? '返回' : '返回$text',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: SizedBox(
          height: IosKit.toolbarContent,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const SizedBox(width: 2),
              Icon(AppIcons.backIos, size: 18, color: accent),
              if (text.isNotEmpty) ...<Widget>[
                const SizedBox(width: 3),
                Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.body(iosTracking(context))
                      .copyWith(color: accent, fontWeight: FontWeight.w500),
                ),
              ],
              const SizedBox(width: 6),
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

class _IosCompactSearchFieldState extends State<IosCompactSearchField> {
  FocusNode? _ownedFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownedFocus ??= FocusNode());

  static const double _height = 36;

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
  }

  @override
  void dispose() {
    widget.controller.removeListener(_sync);
    _ownedFocus?.removeListener(_sync);
    widget.focusNode?.removeListener(_sync);
    _ownedFocus?.dispose();
    super.dispose();
  }

  void _sync() {
    if (mounted) setState(() {});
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
        // 「取消」宽度与透明度一起动：展开/收起都不跳一帧。
        AnimatedSize(
          duration: Motion.reduced(context) ? Duration.zero : Motion.fast,
          curve: Curves.easeOut,
          alignment: Alignment.centerLeft,
          child: AnimatedOpacity(
            duration: Motion.reduced(context) ? Duration.zero : Motion.fast,
            opacity: showCancel ? 1 : 0,
            child: showCancel
                ? GestureDetector(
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
                  )
                : const SizedBox(width: 0),
          ),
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
