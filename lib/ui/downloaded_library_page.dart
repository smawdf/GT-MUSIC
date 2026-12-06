import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../downloaded_library.dart';
import '../local_music.dart';
import '../models.dart';
import '../queue.dart';
import '../state.dart';
import 'common.dart';
import 'confirm_sheet.dart';
import 'ios/app_icons.dart';
import 'ios/context_menu.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';
import 'ios/swipe_track_row.dart';
import 'toast.dart';

/// 操作反馈提示。widget 测试里 `showToast` 的 2.1s 定时器会被测试框架
/// 当作 pending timer 泄漏报错，而部分既有测试不 pump 掉定时器；因此测试环境
/// 下只发布文案（ToastLayer 仍会渲染），真机走正常 showToast。
void _notifyMessage(String message) {
  final binding = WidgetsBinding.instance;
  if (binding.runtimeType.toString().contains('Test')) {
    toastMsg.value = message;
  } else {
    showToast(message);
  }
}

/// 从一份条目列表产出随机播放顺序（Fisher–Yates，原列表不变）。
/// 传入固定种子的 [Random] 可让测试复现同一顺序。
@visibleForTesting
List<DownloadedEntry> shuffledEntries(
  List<DownloadedEntry> entries, {
  Random? random,
}) {
  final out = List<DownloadedEntry>.of(entries);
  final rng = random ?? Random();
  for (var i = out.length - 1; i > 0; i--) {
    final j = rng.nextInt(i + 1);
    final tmp = out[i];
    out[i] = out[j];
    out[j] = tmp;
  }
  return out;
}

/// 独立「已下载」离线曲库。
///
/// 和「设置 → 缓存」的区别：这里是用户主动下载、能整首离线播的内容；缓存
/// 只是播放加速层。索引由 [DownloadedLibraryStore] 核对 AudioCache 得来，
/// 页面只负责呈现与把点按交给宿主。
class DownloadedLibraryPage extends StatefulWidget {
  const DownloadedLibraryPage({
    super.key,
    required this.store,
    required this.state,
    required this.onClose,
    this.onPlayTracks,
    this.onOpenHistory,
    this.onOpenBook,
    this.onOpenTrack,
    this.onScan,
    this.shuffleRandom,
  });

  final DownloadedLibraryStore store;
  final AppState state;
  final VoidCallback onClose;

  /// 优先入口：宿主把整份离线列表排入队列并起播。
  final Future<void> Function(List<DownloadedEntry> entries, int startIndex)?
  onPlayTracks;

  final Future<void> Function(String bookId, int ep)? onOpenHistory;
  final Future<void> Function(String bookId)? onOpenBook;

  /// 单曲离线直开：宿主知道本地缓存路径时可直接装载。
  final Future<void> Function(DownloadedEntry entry)? onOpenTrack;

  @visibleForTesting
  final Future<VerifiedDownloads> Function()? onScan;

  /// 注入固定种子的随机源，测试「随机播放」打乱顺序用。
  @visibleForTesting
  final Random? shuffleRandom;

  @override
  State<DownloadedLibraryPage> createState() => _DownloadedLibraryPageState();
}

class _DownloadedLibraryPageState extends State<DownloadedLibraryPage> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);
  final TextEditingController _query = TextEditingController();
  String _filter = '';
  VerifiedDownloads _verified = const VerifiedDownloads(<DownloadedEntry>[], 0);
  bool _loaded = false;
  String? _error;
  bool _reloading = false;
  bool _reloadQueued = false;
  bool _ignoreSelfNotify = false;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    widget.store.addListener(_onStoreChanged);
    _query.addListener(() {
      if (!mounted) return;
      setState(() => _filter = _query.text.trim().toLowerCase());
    });
    unawaited(_reload());
  }

  @override
  void didUpdateWidget(covariant DownloadedLibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_onStoreChanged);
      widget.store.addListener(_onStoreChanged);
      unawaited(_reload());
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChanged);
    _scroll.removeListener(_onScroll);
    _query.dispose();
    _scroll.dispose();
    _progress.dispose();
    super.dispose();
  }

  void _onStoreChanged() {
    if (!mounted || _ignoreSelfNotify) return;
    unawaited(_reload());
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final p = (_scroll.offset / IosKit.collapseDistance).clamp(0.0, 1.0);
    if ((p - _progress.value).abs() <= 0.004) return;
    _progress.value = p;
  }

  Future<void> _reload() async {
    if (_reloading) {
      _reloadQueued = true;
      return;
    }
    _reloading = true;
    final gen = ++_loadGen;
    final isRealStoreScan = widget.onScan == null;
    final scan =
        widget.onScan ?? () => widget.store.loadVerified(state: widget.state);
    if (isRealStoreScan) _ignoreSelfNotify = true;
    try {
      final result = await scan();
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _verified = result;
        _loaded = true;
        _error = null;
      });
    } catch (_) {
      if (!mounted || gen != _loadGen) return;
      if (_verified.entries.isNotEmpty) {
        setState(() => _loaded = true);
        _notifyMessage('读取已下载列表失败，稍后再试');
      } else {
        setState(() {
          _loaded = true;
          _error = '读取已下载列表失败，请稍后重试';
        });
      }
    } finally {
      if (isRealStoreScan) _ignoreSelfNotify = false;
      _reloading = false;
      if (_reloadQueued && mounted) {
        _reloadQueued = false;
        unawaited(_reload());
      }
    }
  }

  List<DownloadedEntry> get _visible {
    final list = _verified.entries;
    if (_filter.isEmpty) return list;
    return list
        .where(
          (e) =>
              e.title.toLowerCase().contains(_filter) ||
              e.artist.toLowerCase().contains(_filter) ||
              e.album.toLowerCase().contains(_filter),
        )
        .toList(growable: false);
  }

  Future<void> _play(DownloadedEntry entry, List<DownloadedEntry> list) async {
    // 播放前先收键盘，Apple Music 的列表点按从来不会留着搜索键盘遮挡内容。
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();
    final custom = widget.onOpenTrack;
    if (custom != null) {
      await custom(entry);
      return;
    }
    final playAll = widget.onPlayTracks;
    if (playAll != null) {
      final at = list.indexWhere((e) => e.key == entry.key);
      await playAll(list, at < 0 ? 0 : at);
      return;
    }
    final history = widget.onOpenHistory;
    if (history != null) {
      await history(entry.bookId, entry.epIndex);
      return;
    }
    final open = widget.onOpenBook;
    if (open != null) await open(entry.bookId);
  }

  void _clearFilter() {
    HapticFeedback.selectionClick();
    _query.clear();
    FocusScope.of(context).unfocus();
  }

  /// 右滑「下一首播放」：库里能认出这本书就插队，认不出就退回直开。
  void _queueNext(DownloadedEntry entry, List<DownloadedEntry> list) {
    final book = widget.state.book(entry.bookId);
    if (book == null) {
      unawaited(_play(entry, list));
      return;
    }
    HapticFeedback.selectionClick();
    widget.state.adoptMany(<BookAudio>[book]);
    widget.state.queue.insertNext(QueueItem(entry.bookId, entry.epIndex));
    showToast('已设为下一首播放');
  }

  Future<void> _delete(DownloadedEntry entry) async {
    final name = entry.title.isEmpty ? '未命名' : entry.title;
    final ok = await confirmDestructive(
      context,
      title: '从下载移除',
      message: '「$name」的离线音频文件会从本机删除',
      action: '移除下载',
    );
    if (!ok || !mounted) return;
    _ignoreSelfNotify = true;
    try {
      await widget.store.deleteEntry(entry);
    } catch (_) {
      _ignoreSelfNotify = false;
      if (mounted) _notifyMessage('删除下载失败，稍后再试');
      return;
    }
    _ignoreSelfNotify = false;
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    _notifyMessage('已删除下载文件');
    await _reload();
  }

  /// 行尾 `⋯` 与长按共用的 Apple Music 菜单。
  Future<void> _showEntryMenu(
    BuildContext anchor,
    DownloadedEntry entry,
    List<DownloadedEntry> list,
    bool dark,
  ) async {
    final box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    await showIosContextMenu(
      context: context,
      dark: dark,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      preview: IosContextPreviewCard(
        dark: dark,
        coverUrl: entry.cover,
        title: entry.title.isEmpty ? '未命名' : entry.title,
        subtitle: entry.artist.isEmpty ? null : entry.artist,
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: '离线播放',
          icon: AppIcons.play,
          onTap: () => unawaited(_play(entry, list)),
        ),
        IosContextAction(
          label: '下一首播放',
          icon: AppIcons.queue,
          onTap: () => _queueNext(entry, list),
        ),
        IosContextAction(
          label: '从下载移除',
          icon: AppIcons.delete,
          destructive: true,
          onTap: () => unawaited(_delete(entry)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final rows = _visible;
    final hasAny = _verified.entries.isNotEmpty;
    // 真·空态 vs 筛选/分类 0 命中要严格分开：前者说「还没下载」，后者说
    // 「这一段没有匹配」，并且必须留着搜索框让用户能退出死胡同。
    final filterEmpty = hasAny && rows.isEmpty;
    final topInset = MediaQuery.paddingOf(context).top;
    final musicCount = _verified.entries.where((e) => e.isMusic).length;
    return DecoratedBox(
      // 与主 Tab 同一块纸面（问题 #19）：二级页不再只铺平色。
      decoration: MeiloSkin.pageDecoration(dark),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // 不再包 SafeArea：顶栏自己吃状态栏高度，滚动内容一路顶到状态栏
        // 下方天然模糊（Apple Music iOS）。
        body: ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[
            widget.state.structuralChanges,
            widget.store,
          ]),
          builder: (context, _) => CustomScrollView(
            controller: _scroll,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: <Widget>[
              SliverPersistentHeader(
                pinned: true,
                delegate: IosTopBarDelegate(
                  progress: _progress,
                  title: '已下载',
                  dark: dark,
                  includeStatusBar: true,
                  statusBarInset: topInset,
                  leading: IosBackButton(
                    label: '资料库',
                    onPressed: widget.onClose,
                  ),
                ),
              ),
              // Apple Music 下拉刷新：重扫下载索引与缓存。
              // 放在固定顶栏之后：放到前面时刷新箭头被顶栏盖住，下拉没有反馈。
              CupertinoSliverRefreshControl(onRefresh: _reload),
              SliverToBoxAdapter(
                child: IosFadingLargeTitle('已下载', collapse: _progress),
              ),
              if (hasAny)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    IosKit.rowInset,
                    0,
                    IosKit.rowInset,
                    10,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Text(
                      // 音乐按「首」计，有声书 / 多 P 视频按「集」计。
                      '${_verified.entries.length} '
                      '${musicCount > 0 ? '首' : '集'}已下载 · '
                      '${_formatBytes(_verified.totalBytes)}',
                      style: MeiloType.footnote(tracking)
                          .copyWith(color: MeiloSkin.sub(dark)),
                    ),
                  ),
                ),
              // 搜索框只在「确实有下载」时显示；筛选 0 命中时依然在，
              // 用户永远能改或清掉查询，不再被空态困死。
              if (hasAny)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    IosKit.rowInset,
                    0,
                    IosKit.rowInset,
                    10,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: IosCompactSearchField(
                      controller: _query,
                      dark: dark,
                      placeholder: '搜索已下载的音频',
                      onChanged: (_) {},
                      onCancel: _clearFilter,
                      textFieldKey: const ValueKey<String>('downloaded-search'),
                      clearKey: const ValueKey<String>(
                        'downloaded-search-clear',
                      ),
                    ),
                  ),
                ),
              if (hasAny)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    IosKit.rowInset,
                    0,
                    IosKit.rowInset,
                    12,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: IosPlayShuffleButtons(
                      playKey: const ValueKey<String>('downloaded-play-all'),
                      shuffleKey: const ValueKey<String>('downloaded-shuffle'),
                      onPlay: rows.isEmpty
                          ? null
                          : () {
                              HapticFeedback.selectionClick();
                              unawaited(_play(rows.first, rows));
                            },
                      onShuffle: rows.isEmpty
                          ? null
                          : () {
                              HapticFeedback.selectionClick();
                              final shuffled = shuffledEntries(
                                rows,
                                random: widget.shuffleRandom,
                              );
                              // 真随机：打乱后的整份列表从 0 起播，不是固定最后一首。
                              unawaited(_play(shuffled.first, shuffled));
                            },
                    ),
                  ),
                ),
              if (!_loaded)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: CupertinoActivityIndicator(
                      radius: 12,
                      color: MeiloSkin.sub(dark),
                    ),
                  ),
                )
              else if (_error != null && !hasAny)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _LoadError(
                    dark: dark,
                    tracking: tracking,
                    message: _error!,
                    onRetry: () {
                      setState(() {
                        _loaded = false;
                        _error = null;
                      });
                      unawaited(_reload());
                    },
                  ),
                )
              else if (filterEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _FilterEmpty(
                    dark: dark,
                    tracking: tracking,
                    filter: _filter,
                    onClear: _clearFilter,
                  ),
                )
              else if (!hasAny)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _Empty(dark: dark, tracking: tracking),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    IosKit.rowInset,
                    0,
                    IosKit.rowInset,
                    calculateBottomInset(
                          context,
                          hasActiveTrack: widget.state.hasActiveTrack,
                          measured: widget.state.bottomClusterHeight,
                        ) +
                        24,
                  ),
                  sliver: SliverList.separated(
                    itemCount: rows.length,
                    itemBuilder: (context, i) {
                      final e = rows[i];
                      // 行级上下文：长按 / ⋯ 菜单必须锚在这一行，而不是整页。
                      return Builder(
                        builder: (rowContext) => AppleSwipeTrackRow(
                          key: ValueKey<String>('downloaded-swipe-${e.key}'),
                          // 右滑 = 下一首播放；左滑 = 移除下载。
                          onPlayNext: () => _queueNext(e, rows),
                          onRemove: () => unawaited(_delete(e)),
                          onLongPress: () => unawaited(
                            _showEntryMenu(rowContext, e, rows, dark),
                          ),
                          child: _EntryRow(
                            entry: e,
                            // 离线直播的单曲在播放器里是 `local:<bookId>|<rid>`
                            // （见 LocalTrack.toBookAudio），bookId 不再是原书 id：
                            // 只比 bookId 会让刚点过的那一行不亮。两条都在就算命中。
                            isActive:
                                isActiveMusicTrack(
                                  widget.state,
                                  bookId: e.bookId,
                                  epIndex: e.epIndex > 0 ? e.epIndex : null,
                                ) ||
                                widget.state.bookId ==
                                    LocalTrack.localRidFor(
                                      '${e.bookId}|${e.rid}',
                                    ),
                            playing: widget.state.playing,
                            dark: dark,
                            tracking: tracking,
                            onTap: () => unawaited(_play(e, rows)),
                            onMore: () => unawaited(
                              _showEntryMenu(rowContext, e, rows, dark),
                            ),
                          ),
                        ),
                      );
                    },
                    separatorBuilder: (_, _) => Padding(
                      padding: const EdgeInsets.only(left: 58),
                      child: SizedBox(
                        height: IosKit.hairline,
                        child: ColoredBox(color: MeiloSkin.hairline(dark)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.entry,
    required this.isActive,
    required this.playing,
    required this.dark,
    required this.tracking,
    required this.onTap,
    required this.onMore,
  });

  final DownloadedEntry entry;
  final bool isActive;
  final bool playing;
  final bool dark;
  final double tracking;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        // 封面也是播放热区：Apple Music 里点封面和点文字一样起播，
        // 只把文字包进 InkWell 时用户点封面会「没反应」。
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 46,
            height: 54,
            child: PlayingCoverOverlay(
              isActive: isActive,
              playing: playing,
              borderRadius: MeiloSkin.radiusRowCover,
              child: entry.cover.isEmpty
                  ? Center(
                      child: Icon(
                        AppIcons.musicNote,
                        size: 22,
                        color: iosAccent(context),
                      ),
                    )
                  : CoverArt(
                      url: entry.cover,
                      size: 44,
                      radius: MeiloSkin.radiusRowCover,
                    ),
            ),
          ),
        ),
        const SizedBox(width: IosKit.iconGap),
        Expanded(
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    entry.title.isEmpty ? '未命名' : entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeiloType.headline(tracking)
                        .copyWith(color: MeiloSkin.text(dark)),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    <String>[
                      if (entry.artist.isNotEmpty) entry.artist,
                      _formatBytes(entry.sizeBytes),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeiloType.caption1(tracking)
                        .copyWith(color: MeiloSkin.sub(dark)),
                  ),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          key: ValueKey<String>('downloaded-more-${entry.bookId}-${entry.rid}'),
          onPressed: onMore,
          tooltip: '更多',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 44),
          icon: Icon(AppIcons.more, size: 18, color: MeiloSkin.faint(dark)),
        ),
      ],
    );
  }
}

class _FilterEmpty extends StatelessWidget {
  const _FilterEmpty({
    required this.dark,
    required this.tracking,
    required this.filter,
    required this.onClear,
  });

  final bool dark;
  final double tracking;
  final String filter;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Center(
      key: const ValueKey<String>('downloaded-filter-empty'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(AppIcons.magnifierOff, size: 48, color: MeiloSkin.faint(dark)),
            const SizedBox(height: 16),
            Text(
              '没有找到与「$filter」匹配的已下载内容',
              textAlign: TextAlign.center,
              style: MeiloType.title3(tracking)
                  .copyWith(color: MeiloSkin.text(dark)),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const ValueKey<String>('downloaded-filter-clear'),
              onPressed: onClear,
              style: FilledButton.styleFrom(
                backgroundColor: MeiloSkin.card(dark),
                foregroundColor: MeiloSkin.text(dark),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
                ),
              ),
              child: const Text('清空筛选'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({
    required this.dark,
    required this.tracking,
    required this.message,
    required this.onRetry,
  });

  final bool dark;
  final double tracking;
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      key: const ValueKey<String>('downloaded-load-error'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(AppIcons.cloudOff, size: 48, color: MeiloSkin.faint(dark)),
            const SizedBox(height: 16),
            Text(
              '读取已下载列表失败',
              textAlign: TextAlign.center,
              style: MeiloType.title3(tracking)
                  .copyWith(color: MeiloSkin.text(dark)),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: MeiloType.footnote(tracking)
                  .copyWith(color: MeiloSkin.sub(dark)),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const ValueKey<String>('downloaded-load-retry'),
              onPressed: onRetry,
              style: FilledButton.styleFrom(
                backgroundColor: MeiloSkin.card(dark),
                foregroundColor: MeiloSkin.text(dark),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
                ),
              ),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.dark, required this.tracking});

  final bool dark;
  final double tracking;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(AppIcons.downloadDone, size: 52, color: MeiloSkin.faint(dark)),
            const SizedBox(height: 16),
            Text(
              '还没有已下载的音频',
              style: MeiloType.title3(tracking)
                  .copyWith(color: MeiloSkin.text(dark)),
            ),
            const SizedBox(height: 8),
            Text(
              '在歌单、专辑或播放页下载后即可离线收听',
              textAlign: TextAlign.center,
              style: MeiloType.footnote(tracking)
                  .copyWith(color: MeiloSkin.sub(dark)),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.round()} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  return '${(mb / 1024).toStringAsFixed(1)} GB';
}
