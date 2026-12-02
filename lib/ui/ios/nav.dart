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

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/meilo_skin.dart';
import '../../core/meilo_type.dart';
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
    Widget background = ColoredBox(
      color: canvas.withValues(alpha: tint),
    );
    if (p > 0.02) {
      background = ClipRect(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18 * p, sigmaY: 18 * p),
          child: background,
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

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: collapse,
      builder: (BuildContext context, double value, Widget? child) {
        final double p = value.clamp(0.0, 1.0);
        return Opacity(
          opacity: (1.0 - p * fadeFactor).clamp(0.0, 1.0),
          child: IgnorePointer(
            ignoring: p > hideGestureFrom,
            child: child,
          ),
        );
      },
      // 大标题本身不随进度重建：只有外面那层 Opacity 在变。
      child: IosLargeTitle(title, trailing: trailing),
    );
  }
}
