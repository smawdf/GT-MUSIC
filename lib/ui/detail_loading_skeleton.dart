/// 详情页（歌单 / 专辑 / 歌手）的静态骨架屏。
///
/// 与首页 / 发现页同一条低功耗原则：所有占位都是纯静态的半透明白色块，不挂
/// CircularProgressIndicator，也没有无限 shimmer / AnimationController.repeat()。
/// 已知的头图、标题、副标题在请求回来之前就画出来，所以数据到了只要直接换树，
/// 不需要 AnimatedSwitcher 去做重叠淡出 —— 测试在请求完成后 pump 两帧就断言
/// 标题只有一份，旧 loading 树绝不能留在树上。
library;

import 'package:flutter/material.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import 'common.dart';
import 'detail_scroll_header.dart';
import 'ios/kit.dart';

class DetailLoadingSkeleton extends StatelessWidget {
  const DetailLoadingSkeleton({
    super.key,
    required this.coverUrl,
    required this.title,
    this.subtitle,
    required this.topInset,
    this.coverSize = 240.0,
    this.heroHeight = 320.0,
    this.isArtist = false,
    this.rowCount = 6,
  });

  final String coverUrl;
  final String title;
  final String? subtitle;
  final double topInset;
  final double coverSize;
  final double heroHeight;
  final bool isArtist;
  final int rowCount;

  static const Key listKey = ValueKey('detail-loading-skeleton');

  bool get _hasSubtitle =>
      subtitle != null && subtitle!.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return SingleChildScrollView(
      // 矮屏测试视口里内容比屏幕高：不会爬到 RenderFlex overflow。
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (isArtist) _artistHero(context, tracking) else _albumHeader(context, tracking),
          const SizedBox(height: 20),
          // 与加载后的 DetailPlayShuffleBar 严丝合缝：同样的 pagePad 内距、
          // 12dp 间距、46dp 高、radiusHero 圆角，数据到了只换内容不跳版式。
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _bar(
                    DetailPlayShuffleBar.height,
                    radius: MeiloSkin.radiusHero,
                    alpha: 0.14,
                  ),
                ),
                const SizedBox(width: DetailPlayShuffleBar.gap),
                Expanded(
                  child: _bar(
                    DetailPlayShuffleBar.height,
                    radius: MeiloSkin.radiusHero,
                    alpha: 0.14,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
            child: _bar(13, width: 84, radius: 6, alpha: 0.14),
          ),
          const SizedBox(height: 12),
          KeyedSubtree(
            key: listKey,
            child: Column(
              children: <Widget>[
                for (var i = 0; i < rowCount; i++) _row(i),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  /// 歌单 / 专辑：与详情页同形的大封面 + 居中标题。
  Widget _albumHeader(BuildContext context, double tracking) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        SizedBox(height: topInset + 14),
        Container(
          decoration: const BoxDecoration(
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Color(0x59000000),
                blurRadius: 34,
                offset: Offset(0, 16),
              ),
            ],
          ),
          child: CoverArt(url: coverUrl, size: coverSize, radius: 14),
        ),
        const SizedBox(height: 22),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
          child: Text(
            title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: MeiloType.style(
              size: 26,
              lineHeight: 32,
              weight: FontWeight.w700,
              color: Colors.white,
              tracking: tracking,
            ),
          ),
        ),
        if (_hasSubtitle) ...<Widget>[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
            child: Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: MeiloType.footnote(tracking).copyWith(
                color: Colors.white.withValues(alpha: 0.68),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 歌手：贴屏顶的满宽头图 + 压在图底的大字名字。
  Widget _artistHero(BuildContext context, double tracking) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          height: heroHeight,
          width: double.infinity,
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: CoverArt(
                  url: coverUrl,
                  size: heroHeight,
                  radius: 0,
                  expand: true,
                ),
              ),
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[
                        Colors.transparent,
                        Color(0x6B000000),
                      ],
                      stops: <double>[0.40, 1.0],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: MeiloSkin.pagePad,
                right: MeiloSkin.pagePad,
                bottom: 16,
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.style(
                    size: 32,
                    lineHeight: 38,
                    weight: FontWeight.w700,
                    color: Colors.white,
                    tracking: tracking,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_hasSubtitle)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MeiloSkin.pagePad,
              vertical: 10,
            ),
            child: Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeiloType.footnote(tracking).copyWith(
                color: Colors.white.withValues(alpha: 0.68),
              ),
            ),
          ),
      ],
    );
  }

  /// 列表行骨架：44 方封面 + 长短错开的两条文字 + 时长 + 发丝线。
  Widget _row(int i) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
          child: SizedBox(
            height: 60,
            child: Row(
              children: <Widget>[
                _bar(44, width: 44, radius: MeiloSkin.radiusRowCover, alpha: 0.12),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: 0.52 + (i % 3) * 0.12,
                        child: _bar(13, radius: 6, alpha: 0.15),
                      ),
                      const SizedBox(height: 8),
                      FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: 0.34 + (i % 2) * 0.10,
                        child: _bar(10, radius: 5, alpha: 0.08),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _bar(10, width: 30, radius: 5, alpha: 0.08),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 56),
          child: Container(height: 0.5, color: Colors.white.withValues(alpha: 0.08)),
        ),
      ],
    );
  }

  Widget _bar(
    double height, {
    double? width,
    double radius = 6,
    double alpha = 0.14,
  }) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: alpha),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}
