import 'ios/app_icons.dart';

import 'package:flutter/material.dart';

import '../core/am_layout.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import 'am_lossless_badge.dart';
import 'common.dart';
import 'marquee_text.dart';

/// 播放面板顶部那根抓手。
///
/// 58×4 的白条，封面态与歌词态都在同一个位置 —— 它是「这一整块是同一个面板，
/// 只是里面换了一格」的唯一视觉证据。少了它，两种态互切就像换了一页。
///
/// 视觉只有 4dp 高，但命中区撑到 [AmLayout.handleHit]：抓得住才叫抓手。
class AmHandle extends StatelessWidget {
  const AmHandle({super.key, required this.dark, this.onTap});

  final bool dark;

  /// 轻点收起面板。（源码里抓手本身只负责拖拽，返回靠手势；我们保留一个
  /// 点按入口，因为车机上单手拖拽不如点一下稳。）
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = dark
        ? Colors.white.withValues(alpha: AmLayout.handleAlpha)
        : Colors.black.withValues(alpha: 0.22);
    final bar = Container(
      width: AmLayout.handleWidth,
      height: AmLayout.handleHeight,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AmLayout.handleHeight / 2),
      ),
    );
    // 白条贴顶放（[AmLayout.handleTop]），不是垂直居中：MeiloX 的抓手落在
    // 状态栏下面 7dp，居中会把它压到 20dp 处，与封面挤在一起。
    return SizedBox(
      height: AmLayout.handleHit,
      child: Align(
        alignment: Alignment.topCenter,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: AmLayout.handleWidth + 48,
            height: AmLayout.handleHit,
            child: Column(
              children: [
                const SizedBox(height: AmLayout.handleTop),
                bar,
                const Spacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 歌名 / 歌手 + 右侧两颗圆钮（星标、更多）。
///
/// 为什么把星标搬到歌名这一行：收藏是「对这首歌」的动作，之前挂在顶行右侧，
/// 离歌名隔了一整张封面，眼睛要横跨半屏才连得起来。MeiloX 把它放在标题行
/// 末端（`Title.kt:111-172`），读起来是「The Cure ★ ⋯」，一句话读完。
class AmTitleRow extends StatelessWidget {
  const AmTitleRow({
    super.key,
    required this.title,
    required this.artist,
    required this.dark,
    required this.tracking,
    required this.liked,
    required this.onLike,
    this.onMore,
    this.onArtistTap,
    this.accent,
    this.favoriteBuilder,
    this.explicit = false,
    this.titleSize = AmLayout.titleSize,
    this.artistSize = AmLayout.artistSize,
    this.coverSlot = 0,
    this.coverGap = 0,
  });

  final String title;
  final String artist;
  final bool dark;
  final double tracking;
  final bool liked;
  final VoidCallback onLike;
  final VoidCallback? onMore;

  /// 歌手名按下去做什么。为空 = 这行歌手只是字（听书语境下歌手是「播讲人」，
  /// 没有对应的检索页）。非空时给歌手那一行加一层点击区，语义标成 button，
  /// 屏幕阅读器才会把它读成「可点」。
  final VoidCallback? onArtistTap;

  /// 星标按下后的颜色。null 走主题强调色由调用方决定，这里只做兜底。
  final Color? accent;

  /// 可选：用调用方提供的星标替换默认的 [AmRoundAction]。
  ///
  /// 播放页要在这颗星上挂弹跳 / 光环动画，而控制器必须跟着播放页 lifecycle
  /// 走；留这个口子后 [AmTitleRow] 仍是纯展示组件，两者的默认值也保持原样，
  /// 其它调用点与既有测试不受影响。
  final Widget Function(
    BuildContext context,
    IconData icon,
    Color color,
    bool liked,
    VoidCallback onTap,
  )?
  favoriteBuilder;

  /// 显式内容（标题带 (Explicit) 或调用方显式传入）时在歌名右侧摆一枚 E 小牌。
  final bool explicit;

  final double titleSize;
  final double artistSize;

  /// 左侧给封面留的格子宽度。0 = 封面态（文字贴着内距起排）。
  ///
  /// 歌词态那一行是「68dp 小封面 + 12dp 缝 + 文字」，和封面态**只差这一格**
  /// 与字号。把它做成参数，同一行就能从封面态一路长成小标题行 —— 早先分成
  /// 两块各自淡入，spring 的尾巴在 0.88→1 之间要走 250ms，那 250ms 里两颗星
  /// 同时挂在屏上，读起来是重影（实测过渡第 29..32 帧）。格子里的封面由顶层
  /// 那张「会飞的封面」画，这里只管占位。
  final double coverSlot;

  /// 格子与文字之间的缝，跟着 [coverSlot] 一起长。
  final double coverGap;

  @override
  Widget build(BuildContext context) {
    // 星标与旁边那颗 `•••` 同属一套**单色体系**：未收藏是半透明的描边星，
    // 收藏后是同色的实心星（深色底纯白、浅色底纯黑）。早先未收藏态被染成
    // `on`（= 调用方的强调色，播放页是封面提取色）压到 0.8 —— 深色舞台上一颗
    // 半透明的彩色星，跟 ••• 既不同色也不同调，看着像另一个控件的残影。
    final baseInk = dark ? Colors.white : Colors.black;
    final offColor = baseInk.withValues(alpha: AmLayout.actionIconAlpha);
    final onColor = accent ?? baseInk;
    // 这一行的版式高度被控制区的 46dp 槽位钉死（标题行 24 + 2 + 歌手行 19）。
    // 系统大字号的放大会把副标推过线、压到进度条上（2026-11-09 实测 2.0×），
    // 所以这一行锁设计字号；设置页等可滚动界面另有 1.3× 上限。
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.0,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (coverSlot > 0) SizedBox(width: coverSlot, height: coverSlot),
          if (coverGap > 0) SizedBox(width: coverGap),
          Expanded(
            // 只有左侧文本列随曲目交错淡换；右侧星标与 ••• 留在 Row 里，
            // 它们的 widget 身份不随曲目变化，切歌时不会跟着重建或闪一下。
            child: TrackTextSwitcher(
              trackKey: '$title|$artist',
              reduced: Motion.reduced(context),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: MarqueeText(
                          text: title.isEmpty ? '未在播放' : title,
                          style: MeiloType.style(
                            size: titleSize,
                            weight: FontWeight.w700,
                            color: AmColors.title(dark),
                            tracking: tracking,
                          ),
                        ),
                      ),
                      if (explicit || isExplicitTitle(title)) ...[
                        const SizedBox(width: 5),
                        AmExplicitBadge(
                          key: const ValueKey<String>('am-explicit-badge'),
                          color: AmColors.title(dark),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  // 歌手名整行可点：点下去是「找这个歌手的歌」，不是别的动作。
                  // opaque 让 2dp 的缝也算命中，否则手指偏一像素就落到空白上。
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onArtistTap,
                    child: Semantics(
                      button: onArtistTap != null,
                      label: onArtistTap == null ? null : '搜索歌手',
                      child: MarqueeText(
                        text: artist.isEmpty ? '未知歌手' : artist,
                        style: MeiloType.style(
                          size: artistSize,
                          weight: FontWeight.w400,
                          color: dark
                              ? Colors.white.withValues(alpha: 0.64)
                              : Colors.black.withValues(alpha: 0.56),
                          tracking: tracking,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          favoriteBuilder?.call(
                context,
                liked ? AppIcons.favoriteFilled : AppIcons.favorite,
                liked ? onColor : offColor,
                liked,
                onLike,
              ) ??
              AmRoundAction(
                icon: liked ? AppIcons.favoriteFilled : AppIcons.favorite,
                dark: dark,
                color: liked ? onColor : null,
                glyph: AmLayout.actionGlyphStar,
                semanticLabel: liked ? '取消收藏' : '收藏',
                onTap: onLike,
              ),
          if (onMore != null) ...[
            const SizedBox(width: AmLayout.actionGap),
            AmRoundAction(
              icon: AppIcons.more,
              dark: dark,
              semanticLabel: '更多',
              onTap: onMore!,
            ),
          ],
        ],
      ),
    );
  }
}

/// 一颗 30dp 半透明玻璃圆盘钮（34dp 命中区不变）。
///
/// Apple Music iOS 18/26 在歌名行末端的收藏与更多两颗图标下面垫了一层极淡的
/// 圆盘：深色是白 14%、浅色是黑 8%，再围一圈白 10% 的高光细边。它给图标一点
/// 依托，又不像早先那枚 40dp 磨砂圆底那样抢戏、挤掉歌名宽度。
class AmRoundAction extends StatelessWidget {
  const AmRoundAction({
    super.key,
    required this.icon,
    required this.dark,
    required this.semanticLabel,
    this.color,
    this.onTap,
    this.size = AmLayout.actionDot,
    this.glyph = AmLayout.actionGlyph,
  });

  final IconData icon;
  final bool dark;
  final String semanticLabel;
  final Color? color;
  final VoidCallback? onTap;
  final double size;
  final double glyph;

  @override
  Widget build(BuildContext context) {
    // liked 时用强调色；否则白色/黑色 α0.8（源码 Color.White alpha 0.8）。
    final fg =
        color ??
        (dark ? Colors.white : Colors.black).withValues(
          alpha: AmLayout.actionIconAlpha,
        );
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        // 视觉圆盘按 30dp 绘制，外层命中区沿用 34dp，不抬高紧凑标题行。
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: Container(
              key: ValueKey<String>('am-action-disc-$semanticLabel'),
              width: AmLayout.actionDisc,
              height: AmLayout.actionDisc,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: dark
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.black.withValues(alpha: 0.08),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.10),
                  width: 0.5,
                ),
              ),
              child: Center(child: Icon(icon, size: glyph, color: fg)),
            ),
          ),
        ),
      ),
    );
  }
}

/// 进度条下面那一行的中段胶囊：这条直链是从哪儿来的、什么档。
///
/// MeiloX 那个位置挂的是「高品质」（它自己的码率档位）。有档位的平台我们挂档位
/// （网易云、QQ 音乐，点开可切，见 [trailing]）；没有档位的挂源名 —— 听书是五源
/// 自动切换，同一本书今天从回声出、明天从酷我出，写在这里用户才知道刚才那条
/// 卡顿换到了哪。
class AmSourceChip extends StatelessWidget {
  const AmSourceChip({
    super.key,
    required this.label,
    required this.dark,
    required this.tracking,
    this.trailing = false,
    this.leading,
  });

  final String label;
  final bool dark;
  final double tracking;

  /// 兼容旧调用点：保留参数，但不再画下拉箭头 —— Apple Music 的档位胶囊是
  /// 一枚干净的音质徽标，不是表单下拉框。可点性由外层 GestureDetector 提供。
  final bool trailing;

  /// 文字前方的可选矢量标记（如无损双波形徽标）。null 时内距与单文字版一致。
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final labelColor = dark
        ? Colors.white.withValues(alpha: 0.72)
        : Colors.black.withValues(alpha: 0.62);
    final style = MeiloType.style(
      size: 11,
      weight: FontWeight.w600,
      color: labelColor,
      tracking: tracking,
    );
    return Container(
      padding: EdgeInsets.only(
        left: leading != null ? 6 : 8,
        right: 8,
        top: 2,
        bottom: 2,
      ),
      decoration: BoxDecoration(
        color: dark
            ? Colors.white.withValues(alpha: 0.14)
            : Colors.black.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: leading!,
            ),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ),
    );
  }
}
