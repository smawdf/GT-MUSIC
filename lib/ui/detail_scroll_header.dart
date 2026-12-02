/// 详情页（专辑 / 歌单 / 自建歌单）共用的滚动折叠顶栏。
///
/// 三张页面都是同一套 Apple Music 形态：顶栏平时只飘几颗玻璃圆，正文滚到
/// 180dp 之后底衬渐显、260dp 之后标题完全落位；向下拽 surplus 时封面从底部
/// 微微放大。数学抽成纯函数，组件只负责把值画出来，测试可以脱离 Widget 树
/// 直接验算。
library;

import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'pressable.dart';
import 'tint_face.dart';

/// 把滚动偏移换算成顶栏折叠进度（0..1）。
///
/// `end <= start` 是给调用方留的退化开关：直接按有没有越过终点给 0 / 1，
/// 不去做除以零的除法。
double detailTopBarCollapseProgress(
  double offset, {
  double start = 180.0,
  double end = 260.0,
}) {
  if (end <= start) return offset >= end ? 1.0 : 0.0;
  return ((offset - start) / (end - start)).clamp(0.0, 1.0).toDouble();
}

/// 把负向过拽（下拉）的偏移换算成封面放大倍率。
///
/// 只在 `offset < 0` 时生效，最大额外放大 [maxExtra]（默认 14%），
/// 分母 [denominator] 默认 320dp，与三张详情页的大封面尺度同量级。
double detailCoverOverscrollScale(
  double offset, {
  double maxExtra = 0.14,
  double denominator = 320.0,
}) {
  if (offset >= 0) return 1.0;
  final extra = ((-offset) / denominator).clamp(0.0, maxExtra).toDouble();
  return 1.0 + extra;
}

/// 三张详情页共用的吸顶顶栏。
///
/// 本身不带 [Positioned]，由页面决定贴在何处；[topInset] 是状态栏高度，
/// 底衬从屏幕最顶端开始铺，内容行落在状态栏以下 8dp。
class DetailScrollTopBar extends StatelessWidget {
  const DetailScrollTopBar({
    super.key,
    required this.scrollOffset,
    required this.topInset,
    required this.title,
    required this.titleKey,
    required this.tintFace,
    required this.leading,
    this.trailing = const <Widget>[],
    this.collapseStart = 180.0,
    this.collapseEnd = 260.0,
    this.backdropKey,
  });

  /// 由页面 ScrollController 写进来的当前滚动偏移。
  final ValueListenable<double> scrollOffset;

  /// 状态栏高度（MediaQuery.paddingOf(context).top）。
  final double topInset;

  /// 折叠后居中显示的名字。空串时永远不挂载标题，避免静止态重复文本。
  final String title;
  final Key titleKey;
  final TintFace tintFace;
  final Widget leading;

  /// 右侧按钮组；为空时放一枚 42dp 占位，让标题严格居中。
  final List<Widget> trailing;

  final double collapseStart;
  final double collapseEnd;
  final Key? backdropKey;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: scrollOffset,
      builder: (context, offset, _) {
        final p = detailTopBarCollapseProgress(
          offset,
          start: collapseStart,
          end: collapseEnd,
        );
        final mounted = p > 0.02;
        final reduced = Motion.reduced(context);

        // 真正的毛玻璃折叠顶栏：与 ArtistPage._topBar 同一张配方 —— 滚过的封面
        // 与列表隐约透出来，sigma 跟着 p 走；p <= 0.02 时根本不创建 BackdropFilter
        // （零静态开销），底色也降到 p * 0.78 让玻璃层透得进来。
        final Widget bar = DecoratedBox(
          key: backdropKey,
          decoration: BoxDecoration(
            color: tintFace.tone(0.30).withValues(alpha: p * 0.78),
            // 静止态连发丝线都不画，避免和测试里「专辑名 findsOneWidget」
            // 以及静止截图的干净底色打架。
            border: mounted
                ? Border(
                    bottom: BorderSide(
                      color: Colors.white.withValues(alpha: p * 0.14),
                      width: 0.5,
                    ),
                  )
                : null,
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              MeiloSkin.pagePad,
              topInset + 8,
              MeiloSkin.pagePad,
              8,
            ),
            child: SizedBox(
              height: 42,
              child: Row(
                children: <Widget>[
                  leading,
                  const SizedBox(width: 8),
                  Expanded(
                    child: mounted && title.isNotEmpty
                        ? Opacity(
                            opacity: p.clamp(0.0, 1.0).toDouble(),
                            child: Transform.scale(
                              scale: reduced ? 1.0 : (0.92 + 0.08 * p),
                              child: Text(
                                title,
                                key: titleKey,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: MeiloType.style(
                                  size: 16,
                                  lineHeight: 20,
                                  weight: FontWeight.w600,
                                  color: Colors.white,
                                  tracking: iosTracking(context),
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  const SizedBox(width: 8),
                  if (trailing.isNotEmpty) ...trailing,
                  if (trailing.isEmpty) const SizedBox(width: 42),
                ],
              ),
            ),
          ),
        );
        // p <= 0.02 直接返回裸 DecoratedBox：静止态不付一次离屏模糊的代价。
        if (!mounted) return bar;
        return ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18 * p, sigmaY: 18 * p),
            child: bar,
          ),
        );
      },
    );
  }
}

/// Apple Music 详情页共享的双等宽「▶ 播放」「🔀 随机播放」胶囊操作栏。
///
/// 骨架屏 [DetailLoadingSkeleton] 用的是同一组水平内距 / 12dp 间距 / 46dp 高 /
/// radiusHero 圆角的两块占位，所以数据到了直接换树，不会从「双宽胶囊」跳成
/// 「三枚圆钮」。两枚按钮各自 [Expanded]，按下走 [Pressable] 的 0.97 微缩反馈。
class DetailPlayShuffleBar extends StatelessWidget {
  const DetailPlayShuffleBar({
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

  static const double height = 46;
  static const double gap = 12;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _pill(
              key: playKey,
              label: playLabel,
              icon: AppIcons.play,
              onTap: onPlay,
              tracking: tracking,
            ),
          ),
          const SizedBox(width: gap),
          Expanded(
            child: _pill(
              key: shuffleKey,
              label: shuffleLabel,
              icon: AppIcons.shuffle,
              onTap: onShuffle,
              tracking: tracking,
            ),
          ),
        ],
      ),
    );
  }

  Widget _pill({
    Key? key,
    required String label,
    required IconData icon,
    required VoidCallback? onTap,
    required double tracking,
  }) {
    final live = onTap != null;
    return Semantics(
      button: true,
      label: label,
      child: Pressable(
        key: key,
        onTap: onTap,
        builder: (context, pressed) => AnimatedScale(
          scale: pressed ? 0.97 : 1,
          duration: Motion.fast,
          curve: Curves.easeOut,
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: pressed ? 0.28 : 0.18),
              borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
              border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  icon,
                  size: 18,
                  color: live
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.45),
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.style(
                    size: 15,
                    weight: FontWeight.w600,
                    tracking: tracking,
                    color: live
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.45),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
