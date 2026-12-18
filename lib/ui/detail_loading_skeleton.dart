/// 详情页（歌单 / 专辑 / 歌手）的静态骨架屏。
///
/// 与首页 / 发现页同一条低功耗原则：所有占位都是纯静态的半透明白色块，不挂
/// CircularProgressIndicator，也没有无限 shimmer / AnimationController.repeat()。
/// 已知的头图、标题、副标题在请求回来之前就画出来，所以数据到了只要直接换树，
/// 不需要 AnimatedSwitcher 去做重叠淡出 —— 测试在请求完成后 pump 两帧就断言
/// 标题只有一份，旧 loading 树绝不能留在树上。
library;

import 'package:flutter/material.dart';

import '../core/am_layout.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import 'common.dart';
import 'detail_scroll_header.dart';
import 'ios/kit.dart';
import 'playlist_header.dart';

class DetailLoadingSkeleton extends StatefulWidget {
  const DetailLoadingSkeleton({
    super.key,
    required this.coverUrl,
    required this.title,
    this.subtitle,
    required this.topInset,
    this.coverSize = 240.0,
    this.heroHeight = 320.0,
    this.isArtist = false,
    this.isPlaylist = false,
    this.rowCount = 6,
    this.hasCompactAction = false,
    this.headerTitleSize = 26,
    this.headerTitleLineHeight = 32,
    this.headerHorizontal = MeiloSkin.pagePad,
  });

  final String coverUrl;
  final String title;
  final String? subtitle;
  final double topInset;
  final double coverSize;
  final double heroHeight;
  final bool isArtist;
  final bool isPlaylist;
  final int rowCount;

  /// 动作区是否还有一颗紧凑圆钮（自建歌单页的「整理歌曲」）。
  ///
  /// 自建歌单的动作区是「双胶囊 + 10 间距 + 46 圆钮」，骨架只画双胶囊时
  /// 加载完成会把下面整段往上顶 56dp，所以这里也占出那一块。
  final bool hasCompactAction;

  /// 大标题字号 / 行高 / 水平边距。
  ///
  /// 专辑页是 30/36 + 28dp 边距，歌单页是 26/32 + 28dp：骨架必须逐像素
  /// 跟着真实 `_identity` 走，数据回来时才不会「标题跳一下」。
  final double headerTitleSize;
  final double headerTitleLineHeight;
  final double headerHorizontal;

  static const Key listKey = ValueKey('detail-loading-skeleton');

  @override
  State<DetailLoadingSkeleton> createState() => _DetailLoadingSkeletonState();
}

class _DetailLoadingSkeletonState extends State<DetailLoadingSkeleton>
    with SingleTickerProviderStateMixin {
  String? get subtitle => widget.subtitle;
  bool get _hasSubtitle => subtitle != null && subtitle!.trim().isNotEmpty;

  /// 一次性、不重复的轻微淡入：骨架条从 0.55 呼吸到 1.0（1100ms）。
  ///
  /// 刻意不用 repeat()：详情页测试会在骨架还挂着时调用 pumpAndSettle()，
  /// 常驻 ticker 会让测试永远等不到静止。这里入场一次就停，低耗且不扰测试。
  AnimationController? _breathe;
  Animation<double>? _opacity;

  bool _reducedInitialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_reducedInitialized) {
      _reducedInitialized = true;
      if (!Motion.reduced(context)) {
        _breathe = AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 1100),
        )..forward();
        _opacity = CurvedAnimation(parent: _breathe!, curve: Curves.easeOut);
      }
    }
  }

  @override
  void dispose() {
    _breathe?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    final bars = SingleChildScrollView(
      // 矮屏测试视口里内容比屏幕高：不会爬到 RenderFlex overflow。
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (widget.isArtist)
            _artistHero(context, tracking)
          else
            _albumHeader(context, tracking),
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
          if (widget.hasCompactAction) ...[
            const SizedBox(height: 10),
            Center(child: _bar(46, width: 46, radius: 23, alpha: 0.14)),
          ],
          // 真实页面在按钮之后隔一个 gapCard 才到歌曲段标题；标题行自身
          // 上下各留 6 / 10dp。骨架照抄，曲目行不会在加载完成时整体位移。
          const SizedBox(height: MeiloSkin.gapCard),
          Padding(
            padding: EdgeInsets.fromLTRB(
              MeiloSkin.pagePad,
              6,
              MeiloSkin.pagePad,
              10,
            ),
            // 外层 Column 是 stretch：占位条必须自己靠左，否则会被拉成全宽，
            // 加载完成时「N 首歌曲」标题看着像整页移位。
            child: Align(
              alignment: Alignment.centerLeft,
              child: _bar(25, width: 104, radius: 7, alpha: 0.14),
            ),
          ),
          KeyedSubtree(
            key: DetailLoadingSkeleton.listKey,
            child: Column(
              children: <Widget>[
                for (var i = 0; i < widget.rowCount; i++) _row(i),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
    final animation = _opacity;
    if (animation == null || !TickerMode.of(context)) return bars; // ignore: deprecated_member_use
    return FadeTransition(
      opacity: Tween<double>(begin: 0.55, end: 1.0).animate(animation),
      child: bars,
    );
  }

  /// 歌单 / 专辑：与详情页同形的大封面 + 居中标题 + 双行元信息占位。
  Widget _albumHeader(BuildContext context, double tracking) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        SizedBox(
          height:
              widget.topInset +
              (widget.isPlaylist ? PlaylistDetailCover.top : 14),
        ),
        if (widget.isPlaylist)
          PlaylistDetailCover(covers: [widget.coverUrl], size: widget.coverSize)
        else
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
            child: CoverArt(
              url: widget.coverUrl,
              size: widget.coverSize,
              radius: 14,
            ),
          ),
        const SizedBox(height: 22),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.headerHorizontal),
          child: Text(
            widget.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: MeiloType.style(
              size: widget.headerTitleSize,
              lineHeight: widget.headerTitleLineHeight,
              weight: FontWeight.w700,
              color: Colors.white,
              tracking: tracking,
            ),
          ),
        ),
        // 真实专辑页的 _identity 在标题下有两行元信息（艺人·平台 / 日期·N 首），
        // 歌单页是简介 + 来源行。骨架固定预留两行的高度，数据回来时曲目区
        // 不会整体上移。第一行有已知副标题时直接写出来，避免文字跳变。
        const SizedBox(height: 8),
        if (_hasSubtitle)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: widget.headerHorizontal),
            child: Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: MeiloType.footnote(tracking)
                  .copyWith(color: Colors.white.withValues(alpha: 0.78)),
            ),
          )
        else
          _bar(13, width: 150, radius: 6, alpha: 0.10),
        const SizedBox(height: 4),
        _bar(13, width: 104, radius: 6, alpha: 0.08),
      ],
    );
  }

  /// 歌手：贴屏顶的满宽头图 + 下缘 150dp 渐隐 + 图下方的居中名字块。
  ///
  /// 与 [ArtistPage] 的真实布局逐像素对齐（问题 #11）：文字不再压在图上，
  /// 头图只负责画面；名字在头图下方 8dp，34/40dp 居中，副标题再隔 6dp。
  Widget _artistHero(BuildContext context, double tracking) {
    final fadeStart = (1 - 150 / widget.heroHeight).clamp(0.0, 0.98);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          height: widget.heroHeight,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              ClipRect(
                child: ShaderMask(
                  shaderCallback: (rect) => LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: const <Color>[
                      Colors.white,
                      Colors.white,
                      Color(0x00FFFFFF),
                    ],
                    stops: <double>[0.0, fadeStart, 1.0],
                  ).createShader(rect),
                  blendMode: BlendMode.dstIn,
                  child: CoverArt(
                    url: widget.coverUrl,
                    size: widget.heroHeight,
                    radius: 0,
                    expand: true,
                  ),
                ),
              ),
              // 顶部压暗：状态栏与返回键压在亮封面上也读得清。
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[
                        Colors.black.withValues(alpha: 0.38),
                        Colors.black.withValues(alpha: 0.08),
                        Colors.transparent,
                      ],
                      stops: const <double>[0.0, 0.32, 0.60],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
          child: Text(
            widget.title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: MeiloType.style(
              size: 34,
              lineHeight: 40,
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
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: MeiloType.footnote(tracking)
                  .copyWith(color: Colors.white.withValues(alpha: 0.72)),
            ),
          ),
        ] else ...<Widget>[
          const SizedBox(height: 6),
          Center(child: _bar(13, width: 168, radius: 6, alpha: 0.10)),
        ],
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
            height: AmLayout.queueRowHeight,
            child: Row(
              children: <Widget>[
                _bar(
                  44,
                  width: 44,
                  radius: MeiloSkin.radiusRowCover,
                  alpha: 0.12,
                ),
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
          // 与真实曲目行一致：封面 44 + 12 间距 + pagePad(16) = 72。
          padding: const EdgeInsets.only(left: 72),
          child: Container(
            height: 0.5,
            color: Colors.white.withValues(alpha: 0.08),
          ),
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
