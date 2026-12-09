/// 详情页（专辑 / 歌单 / 自建歌单）共用的滚动折叠顶栏。
///
/// 详情页共享 Apple Music 形态：顶栏平时只飘几颗玻璃圆，正文滚到
/// 180dp 之后底衬渐显、260dp 之后标题完全落位；向下拽 surplus 时封面从底部
/// 微微放大。折叠标题放在按钮下层用 Stack 真居中，不随两侧按钮数量偏移。
/// 数学抽成纯函数，组件只负责把值画出来，测试可以脱离 Widget 树直接验算。
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';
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
/// 曲线用指数橡皮筋替代硬截断：在 0- 处导数恰为 1 / denominator（与旧线性
/// 公式灵敏度一致），越往外拽阻力越软、平滑趋近 1 + maxExtra，不会撞硬墙。
double detailCoverOverscrollScale(
  double offset, {
  double maxExtra = 0.14,
  double denominator = 320.0,
}) {
  if (offset >= 0) return 1.0;
  return 1.0 +
      maxExtra * (1.0 - math.exp(offset / (denominator * maxExtra)));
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

  /// 右侧按钮组；标题在独立层居中，不受这里按钮数量影响。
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

        // iOS 26 柔边滚动顶栏：统一复用静态 `_blur18` + 底部羽化渐隐遮罩
        // （不再每滚 1px 重建 sigma 模糊管线，也不画 0.5dp 硬底边线），
        // 下方封面与曲目列表向上滑过时柔和虚化淡出。
        final Color baseTone = tintFace.tone(0.30);
        final Widget foreground = DecoratedBox(
          key: backdropKey,
          decoration: BoxDecoration(
            gradient: mounted
                ? LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      baseTone.withValues(alpha: p * 0.72),
                      baseTone.withValues(alpha: p * 0.52),
                      baseTone.withValues(alpha: 0.0),
                    ],
                    stops: const <double>[0.0, 0.68, 1.0],
                  )
                : null,
            color: mounted ? null : baseTone.withValues(alpha: 0.0),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              MeiloSkin.pagePad,
              topInset + 8,
              MeiloSkin.pagePad,
              8,
            ),
            child: SizedBox(
              height: 44,
              child: Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  // 标题在按钮下层，锚定整条顶栏的几何中心：外层 Center 居中，
                  // 内层用对称的 maxWidth 留出避让空间，因此右侧一颗或两颗
                  // 按钮都不会让标题偏移，也不会与按钮重叠。
                  Positioned.fill(
                    child: Center(
                      child: mounted && title.isNotEmpty
                          ? Opacity(
                              opacity: p.clamp(0.0, 1.0).toDouble(),
                              child: Transform.scale(
                                scale: reduced ? 1.0 : (0.92 + 0.08 * p),
                                child: LayoutBuilder(
                                  builder: (context, boxConstraints) {
                                    // 右侧最多两颗 42dp 按钮 + 8dp 间距 = 92dp；
                                    // 左右各预留 92dp，标题居中且不与按钮重叠。
                                    const reservedEachSide = 92.0;
                                    return ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: (boxConstraints.maxWidth -
                                                2 * reservedEachSide)
                                            .clamp(0.0, double.infinity)
                                            .toDouble(),
                                      ),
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
                                    );
                                  },
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  Row(
                    children: <Widget>[
                      leading,
                      const Spacer(),
                      if (trailing.isNotEmpty) ...trailing,
                      if (trailing.isEmpty) const SizedBox(width: 42),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
        if (!mounted) return foreground;
        return Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              bottom: -16,
              child: IgnorePointer(
                child: IosScrollEdgeBackdrop(
                  progress: p,
                  color: baseTone,
                  dark: true,
                  maxTint: 0.68,
                ),
              ),
            ),
            foreground,
          ],
        );
      },
    );
  }
}

/// Apple Music 详情页共享的双等宽「▶ 播放」「🔀 随机播放」胶囊操作栏。
///
/// 骨架屏 [DetailLoadingSkeleton] 用的是同一组水平内距 / 12dp 间距 / 46dp 高 /
/// 全圆角胶囊的两块占位，所以数据到了直接换树，不会从「双宽胶囊」跳成
/// 「三枚圆钮」。表面是柔光顶缘渐变的半透液态玻璃；两枚按钮各自 [Expanded]，
/// 按下走 [Pressable] 的 0.97 微缩反馈。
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
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap();
              },
        builder: (context, pressed) {
          final reduced = Motion.reduced(context);
          return AnimatedScale(
            scale: pressed && !reduced ? 0.97 : 1,
            duration: Motion.of(
              context,
              pressed ? Motion.press : Motion.base,
            ),
            curve: pressed ? Curves.easeOutCubic : Motion.springSettle,
            child: Container(
              height: height,
              constraints: const BoxConstraints(maxHeight: height),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Colors.white.withValues(alpha: pressed ? 0.30 : 0.22),
                    Colors.white.withValues(alpha: pressed ? 0.22 : 0.14),
                  ],
                ),
                borderRadius: BorderRadius.circular(height / 2),
                border: Border.all(
                  width: 0.5,
                  color: Colors.white.withValues(alpha: 0.22),
                ),
              ),
              child: KeyedSubtree(
                key: key,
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
          );
        },
      ),
    );
  }
}
