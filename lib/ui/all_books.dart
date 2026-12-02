import 'ios/app_icons.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../models.dart';
import 'common.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';

/// 行封面 54dp / 圆角 9dp（`LibraryMobileLayout.kt:696-737`）。
const double _rowCover = 54;

/// 发丝线起点 = 封面宽 + 图标间距：只从文字左缘起画，不顶到行首。
const double _dividerStart = _rowCover + IosKit.iconGap;

/// 居中标题的淡入阈值，与 [IosTopBar] 内部那条 0.35 保持同一口径。
///
/// 展开态（p=0）时顶栏中间必须是空的：大标题就在下面一行，两个「全部书目」
/// 同屏既重复、也会让标题看起来抖了一下。
const double _titleFrom = 0.35;

/// 首页「全部书目」：把源站返回的整批书平铺成一条列表。
///
/// 这里以前接的是「我的书」——那是收藏夹，只装自己收藏的几本。点「查看全部」
/// 却落进收藏夹，是错的落点（用户 m04275 报的就是这个）。
///
/// 视觉按 MeiloX 的二级页落地（`IosPinnedListPage`）：整页不透明（详情页是
/// 一叠纸，不叠在极光上）、返回栏 62dp 钉在顶上、大标题随滚动折叠成居中标题、
/// 行与行之间只有一条从文字左缘起画的 1dp 发丝线。
class AllBooksView extends StatefulWidget {
  const AllBooksView({
    super.key,
    required this.books,
    required this.coverOf,
    required this.totalOf,
    required this.onOpenBook,
    required this.onClose,
    this.activeBookId,
    this.playing = false,
  });

  final List<BookMeta> books;
  final String Function(String bookId) coverOf;
  final int Function(BookMeta book) totalOf;
  final Future<void> Function(String bookId) onOpenBook;
  final VoidCallback onClose;

  /// 正在播放的书（由 Shell 传入）：它那行的封面叠一层正在播放指示。
  final String? activeBookId;
  final bool playing;

  @override
  State<AllBooksView> createState() => _AllBooksViewState();
}

class _AllBooksViewState extends State<AllBooksView> {
  final ScrollController _scroll = ScrollController();

  /// 折叠进度：给 [_TopBarDelegate] 用 ValueListenable，避免整页 setState。
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final p = (_scroll.offset / IosKit.collapseDistance).clamp(0.0, 1.0);
    // 阈值挡住 0.3dp 级的抖动：顶栏里有 BackdropFilter，每帧重建不便宜。
    if ((p - _progress.value).abs() <= 0.004) return;
    _progress.value = p;
  }

  /// 迷你条只要「有当前书」就常驻（暂停也还在），所以判的是 id 非空。
  ///
  /// 为什么不用 `!= null`：Shell 把 `_state.bookId` 直接传下来，没在播时它是
  /// **空串**而不是 null —— 按 null 判会把空串当成「有在播」，没开播也白留
  /// 50dp 的迷你条高度。
  bool get _hasActiveTrack => (widget.activeBookId ?? '').isNotEmpty;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);

    // 画布与全站同源：纯色 / 渐变 / 封面取色三种风格都由 pageDecoration 出一层，
    // Scaffold 铺透明底；顶栏取画布最顶端的颜色，滚动渐显时无色差。
    return DecoratedBox(
      decoration: MeiloSkin.pageDecoration(dark),
      child: Scaffold(
        // 二级页是不透明纸面：`LibraryScreen.kt:213` 浅色 0xFFFFFF、深色纯黑。
        // 让主壳的极光透上来会把正文对比度交给「极光刚好滚到哪」，
        // docs/ui-design.md 第 3 行就是为这件事立的规矩。
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: CustomScrollView(
            controller: _scroll,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: _TopBarDelegate(
                  progress: _progress,
                  leading: IconButton(
                    onPressed: widget.onClose,
                    tooltip: '返回',
                    // 44dp 触控区、18dp 图标：返回是点一下就走的东西，做大只会挤掉标题。
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: MeiloSkin.iconButton,
                      minHeight: MeiloSkin.iconButton,
                    ),
                    icon: const Icon(AppIcons.backIos, size: 18),
                    color: MeiloSkin.text(dark),
                  ),
                  actions: [
                    Text(
                      '${widget.books.length} 部',
                      style: MeiloType.caption1(tracking)
                          .copyWith(color: MeiloSkin.sub(dark)),
                    ),
                  ],
                  dark: dark,
                ),
              ),
              // 大标题随折叠进度淡出、交给顶栏的居中标题：与本地音乐 / 已下载
              // 两页用同一个组件（IosFadingLargeTitle），淡出斜率不必再各写一遍。
              SliverToBoxAdapter(
                child: IosFadingLargeTitle('全部书目', collapse: _progress),
              ),
              if (widget.books.isEmpty)
                // 这份书目来自首页那次抓取（HomeFeed.cached），失败时是空表。
                // 什么都不画会留下一整页空白，看起来像卡死。
                //
                // 空态居中，底下照样得让出常驻底栏：这一页是从首页叠上来的，
                // 玻璃簇还在，不让就会被压在「书目还没取回来」那句上。
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom: calculateBottomInset(
                        context,
                        // 没有 AppState 可读实测值（这一页只拿到 activeBookId），
                        // 走 calculateBottomInset 内部的首帧回退口径。
                        hasActiveTrack: _hasActiveTrack,
                      ),
                    ),
                    child: const IosEmpty(
                      icon: AppIcons.bookOpen,
                      title: '书目还没取回来',
                      message: '返回后下拉刷新首页再试',
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    IosKit.rowInset,
                    0,
                    IosKit.rowInset,
                    // 常驻底栏（问题 #7）：书目列表最后一行停在迷你条上方。
                    calculateBottomInset(
                          context,
                          // 迷你条只要出现过就常驻（暂停也还在），所以按「有当前书」
                          // 而不是「正在播放」留出那 50dp。
                          hasActiveTrack: _hasActiveTrack,
                        ) +
                        24,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate((context, i) {
                      final book = widget.books[i];
                      final total = widget.totalOf(book);
                      return Column(
                        children: [
                          IosListRow(
                            leading: PlayingCoverOverlay(
                              isActive:
                                  widget.activeBookId != null &&
                                  widget.activeBookId == book.id,
                              playing: widget.playing,
                              borderRadius: MeiloSkin.radiusRowCover,
                              child: CoverArt(
                                url: widget.coverOf(book.id),
                                size: _rowCover,
                                radius: MeiloSkin.radiusRowCover,
                              ),
                            ),
                            title: book.title,
                            // 源站标题动辄两行以上，截到两行行高才是齐的。
                            titleMaxLines: 2,
                            subtitle: total > 0
                                ? '${book.artist} · $total 回'
                                : book.artist,
                            onTap: () => widget.onOpenBook(book.id),
                          ),
                          if (i != widget.books.length - 1)
                            Padding(
                              padding: const EdgeInsets.only(
                                left: _dividerStart,
                              ),
                              child: SizedBox(
                                height: IosKit.hairline,
                                child: ColoredBox(
                                  color: MeiloSkin.hairline(dark),
                                ),
                              ),
                            ),
                        ],
                      );
                    }, childCount: widget.books.length),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 钉在顶上的 62dp 栏：折叠过 [IosTopBar] 的淡入阈值，才把标题交给中间的居中小字。
///
/// 没直接用 [IosTopBarDelegate]，因为它把 title 当常量传：展开态也会在树里留一个
/// 同名 Text，页面上于是有两个「全部书目」（大标题 + 看不见的居中标题）。
class _TopBarDelegate extends SliverPersistentHeaderDelegate {
  const _TopBarDelegate({
    required this.progress,
    required this.leading,
    required this.actions,
    required this.dark,
  });

  final ValueListenable<double> progress;
  final Widget leading;
  final List<Widget> actions;
  final bool dark;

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
        title: value > _titleFrom ? '全部书目' : null,
        leading: leading,
        actions: actions,
        dark: dark,
        // 与画布最顶端同色（渐变风格下 = 渐变起点），滚起来不会出现色带。
        backgroundColor: MeiloSkin.pageTop(dark),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _TopBarDelegate old) =>
      old.progress != progress ||
      old.dark != dark ||
      old.leading != leading ||
      old.actions.length != actions.length;
}
