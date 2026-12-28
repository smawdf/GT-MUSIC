/// Apple Music 风格长按 Context Menu。
///
/// 与底部半屏表不同，这一层是「先把目标抬起来、再把整个页面压暗磨砂」：
/// 预览卡 + 贴边毛玻璃菜单一起浮在全屏 BackdropFilter 上，点空白处收起。
/// 只在这里出现全屏模糊；普通页面仍遵守「大面积内容区不铺玻璃」的纪律。
library;

import 'dart:math' as math;
import 'dart:ui' as ui show ImageFilter;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/liquid_glass.dart';
import '../../core/meilo_skin.dart';
import '../../core/meilo_type.dart';
import '../../core/motion.dart';
import '../../core/skin_controller.dart';
import '../../library_playlist.dart';
import '../../library_store.dart';
import '../../music_feed.dart';
import '../common.dart' show CoverArt;
import '../pressable.dart';
import '../toast.dart';
import 'app_icons.dart';
import 'kit.dart';

/// 菜单里的一行动作。图标一律从 [AppIcons] 取，颜色由 [destructive] 决定。
class IosContextAction {
  const IosContextAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.destructive = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool destructive;
}

/// 预览卡与菜单卡共用的圆角：消除外层 ClipRRect 与内层 borderRadius 错位。
const double _kContextRadius = 16;

/// 两卡共用同一组投影（菜单卡由外层 DecoratedBox 绘制，不被 ClipRRect 裁掉）。
const List<BoxShadow> _kContextShadows = <BoxShadow>[
  BoxShadow(
    color: Color(0x33000000),
    blurRadius: 28,
    offset: Offset(0, 12),
  ),
];

/// 0..18σ 的模糊滤镜预先建好：动画帧与稳态都只查表，不再逐帧分配
/// `ImageFilter.blur`（消除长按涨焦过程中的分配抖动）。索引即整数 σ；
/// 非整数进度就近取整，19 档对全屏高斯肉眼无差。
final List<ui.ImageFilter> _kBlurSteps =
    List<ui.ImageFilter>.generate(
      19,
      (i) => ui.ImageFilter.blur(sigmaX: i.toDouble(), sigmaY: i.toDouble()),
      growable: false,
    );

/// 当前是否走半透明磨砂（与 sheet.dart 同口径：减少动态效果 / 高对比度降级为不透明）。
bool _contextFrosted(BuildContext context) =>
    !Motion.reduced(context) &&
    !(MediaQuery.maybeOf(context)?.highContrast ?? false);

/// 当前表面不透明度：frosted 时按 glassTransparency 平滑插值，降级时为 1.0。
double _contextSurfaceAlpha(BuildContext context, bool dark, bool frosted) {
  if (!frosted) return 1.0;
  final double t =
      (SkinScope.maybeOf(context)?.glassTransparency ?? kGlassTransparency)
          .clamp(0.0, 1.0)
          .toDouble();
  return (dark
          ? lerpDouble(0.86, 0.68, t)
          : lerpDouble(0.92, 0.76, t)) ??
      1.0;
}

/// frosted 态的描边用高光柔边，非 frosted / 高对比度用 MeiloSkin.hairline。
BoxBorder _contextBorder(BuildContext context, bool dark, bool frosted) =>
    Border.all(
      color: frosted
          ? Colors.white.withValues(alpha: dark ? 0.14 : 0.58)
          : MeiloSkin.hairline(dark),
      width: 0.5,
    );

/// 两卡共用的底色：有 surfaceTint 时按该封面种子派生，否则走全局 elevated。
Color _contextSurfaceColor(bool dark, Color? surfaceTint) =>
    surfaceTint != null
        ? MeiloSkin.elevatedForSeed(surfaceTint, dark)
        : MeiloSkin.elevated(dark);

/// 菜单里统一的悬浮预览卡：52dp 封面 + 两行文字。
///
/// 曲目、歌单卡都用它，避免各页面各画一张「长得差不多」的卡面。
class IosContextPreviewCard extends StatelessWidget {
  const IosContextPreviewCard({
    super.key,
    required this.coverUrl,
    required this.title,
    this.subtitle,
    required this.dark,
    this.surfaceTint,
  });

  final String coverUrl;
  final String title;
  final String? subtitle;
  final bool dark;

  /// 详情页当前封面取色；非 null 时预览卡与菜单卡用它派生抬升面底色。
  final Color? surfaceTint;

  static const double coverSize = 52;
  static const double radius = _kContextRadius;
  static const double gap = 12;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    final bool frosted = _contextFrosted(context);
    final double alpha = _contextSurfaceAlpha(context, dark, frosted);
    final Color surface = _contextSurfaceColor(dark, surfaceTint);
    return Container(
      key: const ValueKey<String>('ios-context-preview'),
      width: double.infinity,
      padding: const EdgeInsets.all(gap),
      decoration: BoxDecoration(
        color: surface.withValues(alpha: alpha),
        borderRadius: BorderRadius.circular(radius),
        border: _contextBorder(context, dark, frosted),
        boxShadow: _kContextShadows,
      ),
      child: Row(
        children: <Widget>[
          // 封面统一走 [CoverArt]：它带 `imageHeadersFor`（网易云图床认 UA 不认
          // Referer），裸 `Image.network` 对网易云的封面一律 403，长按菜单里
          // 就只剩一块灰占位。
          CoverArt(
            url: coverUrl,
            size: coverSize,
            radius: 9,
            placeholderColor: MeiloSkin.placeholder(dark),
          ),
          const SizedBox(width: gap),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.style(
                    size: MeiloSkin.cardTitle,
                    weight: FontWeight.w600,
                    tracking: tracking,
                    color: MeiloSkin.text(dark),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeiloType.footnote(tracking).copyWith(
                      color: MeiloSkin.sub(dark),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 推荐歌单卡的长按菜单：打开 / 收藏（或取消收藏）。
///
/// 首页与发现页共用，避免两页各写一份「收藏到音乐库」的业务逻辑。短按仍由
/// 调用方照旧处理（[onOpen]），这里只接管长按手势。
Future<void> showPlaylistContextMenu({
  required BuildContext context,
  required bool dark,
  required Rect anchorRect,
  required MusicPlaylist playlist,
  required VoidCallback onOpen,
}) async {
  final entry = playlistEntry(playlist);
  final bool saved = await LibraryStore.contains(entry);
  if (!context.mounted) return;

  await showIosContextMenu(
    context: context,
    dark: dark,
    anchorRect: anchorRect,
    preview: IosContextPreviewCard(
      dark: dark,
      coverUrl: playlist.cover,
      title: playlist.name,
      subtitle: playlist.subtitle.isEmpty ? null : playlist.subtitle,
    ),
    actions: <IosContextAction>[
      IosContextAction(
        label: '打开歌单',
        icon: AppIcons.chevronRight,
        onTap: onOpen,
      ),
      IosContextAction(
        label: saved ? '取消收藏歌单' : '收藏歌单',
        icon: saved ? AppIcons.heartFilled : AppIcons.heartOutline,
        onTap: () async {
          final next = await LibraryStore.toggle(entry);
          showToast(next ? '已收藏这张歌单' : '已取消收藏');
        },
      ),
    ],
  );
}

/// 弹出 Context Menu。
///
/// [anchorRect] 是触发元素在**全屏坐标**里的矩形；传入后会优先把菜单放在它
/// 下方，空间不够时上移，并始终夹在 SafeArea 内。360×640 这类矮屏上，
/// 预览卡 + 菜单卡会作为一个整体一起移动，不会各自溢出。
Future<void> showIosContextMenu({
  required BuildContext context,
  required bool dark,
  required Widget preview,
  required List<IosContextAction> actions,
  Rect? anchorRect,
  Color? surfaceTint,
}) {
  // 与「下一首播放 / 加入队列」共用 Medium：长按已经完成了选中，这一下是
  // 「菜单确实起来了」的确认反馈。
  HapticFeedback.mediumImpact();

  final MediaQueryData media = MediaQuery.of(context);
  final navigator = Navigator.of(context);
  final double screenWidth = media.size.width;
  final double screenHeight = media.size.height;
  final double menuHeight = 46.0 * actions.length + 1.0 * (actions.length - 1);

  // 预览卡高度由内容决定；实测前先用 76dp 起步（52 封面 + 12×2 内距），
  // 挂载后再量真实高度，避免长文本把整叠卡顶出屏幕。
  final _MovementViewModel movement = _MovementViewModel(
    screen: media.size,
    padding: media.padding,
    anchor: anchorRect,
    estimatedPreviewHeight: 76,
    menuHeight: menuHeight,
  );

  final bool reduced = media.disableAnimations;

  return navigator.push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      transitionDuration: reduced
          ? Duration.zero
          : const Duration(milliseconds: 240),
      reverseTransitionDuration: reduced
          ? Duration.zero
          : const Duration(milliseconds: 180),
      pageBuilder: (context, animation, secondaryAnimation) {
        return _IosContextMenuRoute(
          animation: animation,
          dark: dark,
          preview: preview,
          actions: actions,
          anchorRect: anchorRect,
          offset: movement.offset,
          previewHeight: movement.previewHeight,
          menuHeight: menuHeight,
          screenWidth: screenWidth,
          screenHeight: screenHeight,
          padding: media.padding,
          media: media,
          surfaceTint: surfaceTint,
        );
      },
    ),
  );
}

/// 位置计算的纯数据：从 [showIosContextMenu] 里拆出来，便于单测直接验证。
class _MovementViewModel {
  _MovementViewModel({
    required Size screen,
    required EdgeInsets padding,
    required Rect? anchor,
    required double estimatedPreviewHeight,
    required double menuHeight,
  })  : previewHeight = estimatedPreviewHeight,
        offset = _PositionCalculator.calculate(
          screen: screen,
          padding: padding,
          anchor: anchor,
          previewHeight: estimatedPreviewHeight,
          menuHeight: menuHeight,
        );

  final Offset offset;
  final double previewHeight;
}

class _PositionCalculator {
  const _PositionCalculator();

  static Offset calculate({
    required Size screen,
    required EdgeInsets padding,
    required Rect? anchor,
    required double previewHeight,
    required double menuHeight,
  }) {
    const double gap = 12;
    final double top = padding.top + 8;
    final double bottom = screen.height - padding.bottom - 8;
    final double cardWidth = math.min(screen.width - 32, 320).toDouble();
    const double menuWidth = 240.0;
    final double stackWidth = math.max(cardWidth, menuWidth);
    final double totalHeight = previewHeight + gap + menuHeight;

    final double anchorLeft = anchor?.left ?? (screen.width - menuWidth) / 2;
    final double anchorBottom = anchor?.bottom ?? screen.height * 0.45;
    double left = anchorLeft + menuWidth / 2 - stackWidth / 2;
    final double minLeft = padding.left + 8;
    final double maxLeft = screen.width - padding.right - 8 - stackWidth;
    left = maxLeft < minLeft ? minLeft : left.clamp(minLeft, maxLeft);

    double topOfStack = anchorBottom + 12;
    if (topOfStack + totalHeight > bottom) {
      topOfStack = anchor != null
          ? anchor.top - totalHeight - 12
          : bottom - totalHeight;
    }
    if (topOfStack < top) topOfStack = top;
    if (topOfStack + totalHeight > bottom) {
      topOfStack = bottom - totalHeight;
    }
    if (topOfStack < top) topOfStack = top;
    return Offset(left, topOfStack);
  }
}

class _IosContextMenuRoute extends StatefulWidget {
  const _IosContextMenuRoute({
    required this.animation,
    required this.dark,
    required this.preview,
    required this.actions,
    this.anchorRect,
    required this.offset,
    required this.previewHeight,
    required this.menuHeight,
    required this.screenWidth,
    required this.screenHeight,
    required this.padding,
    required this.media,
    this.surfaceTint,
  });

  final Animation<double> animation;
  final bool dark;
  final Widget preview;
  final List<IosContextAction> actions;
  final Rect? anchorRect;
  final Offset offset;
  final double previewHeight;
  final double menuHeight;
  final double screenWidth;
  final double screenHeight;
  final EdgeInsets padding;
  final MediaQueryData media;
  final Color? surfaceTint;

  @override
  State<_IosContextMenuRoute> createState() => _IosContextMenuRouteState();
}

class _IosContextMenuRouteState extends State<_IosContextMenuRoute> {
  late Offset _offset = widget.offset;
  late double _measuredPreviewHeight = widget.previewHeight;
  late Size _lastScreenSize = Size(widget.screenWidth, widget.screenHeight);
  late EdgeInsets _lastPadding = widget.padding;
  final GlobalKey _stackKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  /// 预览卡可能比 76dp 高（双行标题 + 副标），量完把整叠卡重新夹一次。
  void _measure() {
    final context = _stackKey.currentContext;
    if (context == null || !mounted) return;
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final double width = box.size.width;
    final double totalHeight = box.size.height;
    final double menuHeight = widget.menuHeight;
    const double gap = 12;
    final double measuredPreview = totalHeight - gap - menuHeight;
    if ((measuredPreview - _measuredPreviewHeight).abs() < 1) return;
    _measuredPreviewHeight = measuredPreview;

    final double top = _lastPadding.top + 8;
    final double bottom = _lastScreenSize.height - _lastPadding.bottom - 8;
    final double maxLeft =
        _lastScreenSize.width - _lastPadding.right - 8 - width;
    final double minLeft = _lastPadding.left + 8;
    double left = _offset.dx.clamp(minLeft, maxLeft < minLeft ? minLeft : maxLeft);
    double stackedTop = _offset.dy;
    if (stackedTop + totalHeight > bottom) stackedTop = bottom - totalHeight;
    if (stackedTop < top) stackedTop = top;

    setState(() {
      _offset = Offset(left, stackedTop);
    });
  }

  @override
  Widget build(BuildContext context) {
    final MediaQueryData liveMedia = MediaQuery.of(context);
    final MediaQueryData effectiveMedia = liveMedia.copyWith(
      disableAnimations:
          liveMedia.disableAnimations || widget.media.disableAnimations,
      highContrast: liveMedia.highContrast || widget.media.highContrast,
      textScaler: widget.media.textScaler,
    );
    if (liveMedia.size != _lastScreenSize ||
        liveMedia.padding != _lastPadding) {
      _lastScreenSize = liveMedia.size;
      _lastPadding = liveMedia.padding;
      _offset = _PositionCalculator.calculate(
        screen: liveMedia.size,
        padding: liveMedia.padding,
        anchor: widget.anchorRect,
        previewHeight: _measuredPreviewHeight,
        menuHeight: widget.menuHeight,
      );
    }
    final bool reduced = effectiveMedia.disableAnimations;

    final Widget stack = Column(
      key: _stackKey,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.min(effectiveMedia.size.width - 32, 320).toDouble(),
          ),
          child: widget.preview,
        ),
        const SizedBox(height: 12),
        _ContextMenuCard(
          dark: widget.dark,
          actions: widget.actions,
          surfaceTint: widget.surfaceTint,
        ),
      ],
    );

    // 全屏毛玻璃跟着路由动画从 0 平滑涨到 18σ（收起时反向退回 0）：
    // 长按首帧不再整屏硬切一团模糊，而是随着卡片浮起一起「聚焦」。
    // 半透明黑幕也随进度渐入，避免第一帧整屏压暗。
    final Widget blurLayer = AnimatedBuilder(
      animation: widget.animation,
      builder: (context, _) {
        final double p = widget.animation.value.clamp(0.0, 1.0);
        // 高对比度（与 ios/sheet.dart 同口径）：完全跳过 BackdropFilter，
        // 直接给一块干净的实色压暗幕，保证文字与控件对比度不依赖背后内容。
        if (effectiveMedia.highContrast) {
          return ColoredBox(
            color: Colors.black.withValues(
              alpha: (widget.dark ? 0.56 : 0.36) * p,
            ),
          );
        }
        final Widget dimmed = ColoredBox(
          color: Colors.black.withValues(
            alpha: (widget.dark ? 0.36 : 0.18) * p,
          ),
        );
        // 起步临界态（含 reduced 退场至 p==0）先跳过 BackdropFilter；
        // reduced 展示态与常规收尾临界态直接复用 18σ 预建表。
        if (p <= 0.01) return dimmed;
        if (reduced || p >= 0.99) {
          return BackdropFilter(filter: _kBlurSteps[18], child: dimmed);
        }
        return BackdropFilter(
          filter: _kBlurSteps[(18 * p).round().clamp(0, 18)],
          child: dimmed,
        );
      },
    );

    return MediaQuery(data: effectiveMedia, child: Material(
      color: const Color(0x00000000),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey<String>('ios-context-backdrop'),
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).pop(),
              child: blurLayer,
            ),
          ),
          Positioned(
            left: _offset.dx,
            top: _offset.dy,
            // 缩放必须跟着路由动画逐帧算：入场走 springSettle，退场切回无过冲
            // easeInCubic，避免关闭瞬间菜单先放大再缩回。
            child: AnimatedBuilder(
              animation: widget.animation,
              builder: (context, child) {
                final raw = widget.animation.value.clamp(0.0, 1.0);
                final isReversing =
                    widget.animation.status == AnimationStatus.reverse;
                final double curved = isReversing
                    ? Curves.easeInCubic.transform(raw)
                    : Motion.springSettle.transform(raw);
                final double scale = reduced ? 1.0 : 0.88 + 0.12 * curved;
                final double viewportW = effectiveMedia.size.width;
                final double ax = viewportW > 0
                    ? (((_offset.dx + 120) / viewportW) * 2 - 1).clamp(-0.85, 0.85)
                    : 0.0;
                return FadeTransition(
                  opacity: reduced
                      ? AlwaysStoppedAnimation<double>(raw > 0.01 ? 1.0 : 0.0)
                      : widget.animation,
                  child: Transform.scale(
                    scale: scale,
                    alignment: Alignment(ax, -0.8),
                    child: child,
                  ),
                );
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {}, // 吞掉落在卡片空白处的点击，避免误关。
                child: stack,
              ),
            ),
          ),
        ],
      ),
    ));
  }
}

class _ContextMenuCard extends StatelessWidget {
  const _ContextMenuCard({
    required this.dark,
    required this.actions,
    this.surfaceTint,
  });

  final bool dark;
  final List<IosContextAction> actions;
  final Color? surfaceTint;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    final ink = MeiloSkin.text(dark);
    final bool frosted = _contextFrosted(context);
    final double alpha = _contextSurfaceAlpha(context, dark, frosted);
    final Color surface = _contextSurfaceColor(dark, surfaceTint);

    // 阴影画在外层 DecoratedBox 上（不进 ClipRRect），否则被圆角裁掉看不见。
    // 内层 ClipRRect 只负责把菜单行的按压高亮裁进圆角。
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_kContextRadius),
        boxShadow: _kContextShadows,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_kContextRadius),
        child: Container(
          key: const ValueKey<String>('ios-context-menu'),
          width: 240,
          decoration: BoxDecoration(
            color: surface.withValues(alpha: alpha),
            borderRadius: BorderRadius.circular(_kContextRadius),
            border: _contextBorder(context, dark, frosted),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (var i = 0; i < actions.length; i++) ...<Widget>[
                if (i > 0)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: IosKit.rowInset,
                    ),
                    child: SizedBox(
                      height: IosKit.hairline,
                      child: ColoredBox(
                        color: frosted
                            ? MeiloSkin.hairline(dark).withValues(alpha: 0.45)
                            : MeiloSkin.hairline(dark),
                      ),
                    ),
                  ),
                _ContextMenuRow(
                  action: actions[i],
                  dark: dark,
                  tracking: tracking,
                  ink: ink,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ContextMenuRow extends StatelessWidget {
  const _ContextMenuRow({
    required this.action,
    required this.dark,
    required this.tracking,
    required this.ink,
  });

  final IosContextAction action;
  final bool dark;
  final double tracking;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final Color color = action.destructive ? MeiloSkin.destructive(dark) : ink;
    // 中性按压高亮：深色叠 10% 白、浅色叠 6% 黑，不再跟主题色 / 危险红混色。
    final Color pressHighlight = dark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.06);
    return Semantics(
      button: true,
      label: action.label,
      child: Pressable(
        onTap: () {
          final NavigatorState nav = Navigator.of(context);
          nav.pop();
          action.onTap();
        },
        builder: (context, pressed) => Container(
          height: 46,
          color: pressed ? pressHighlight : const Color(0x00000000),
          padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.style(
                    size: 16,
                    tracking: tracking,
                    color: color,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(action.icon, size: 20, color: color),
            ],
          ),
        ),
      ),
    );
  }
}
