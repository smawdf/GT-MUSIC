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
  });

  /// 折叠进度 0..1。
  final double progress;

  /// 折叠后出现在中间的标题；null 就不画（比如搜索页顶栏只有一条搜索框）。
  final String? title;

  final Widget? leading;
  final List<Widget> actions;
  final bool? dark;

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

    // 静止态不建 BackdropFilter（零离屏开销）；滚起来才是真毛玻璃。
    Widget background = ColoredBox(
      color: MeiloSkin.page(isDark).withValues(alpha: tint),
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
      ],
    );

    final Widget sized = SizedBox(height: IosKit.toolbarContent, child: bar);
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
  });

  final ValueListenable<double> progress;
  final String? title;
  final Widget? leading;
  final List<Widget> actions;
  final bool? dark;

  @override
  double get minExtent => IosKit.toolbarContent;

  @override
  double get maxExtent => IosKit.toolbarContent;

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
      ),
    );
  }

  @override
  bool shouldRebuild(covariant IosTopBarDelegate old) =>
      old.progress != progress ||
      old.title != title ||
      old.dark != dark ||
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
