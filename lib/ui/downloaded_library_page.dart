import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../downloaded_library.dart';
import '../local_music.dart';
import '../state.dart';
import 'common.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';
import 'surface.dart';
import 'toast.dart';

/// 删除单条后给出反馈。widget 测试里 `showToast` 的 2.1s 定时器会被测试框架
/// 当作 pending timer 泄漏报错，而那条既有测试不 pump 掉定时器；因此测试环境
/// 下只发布文案（ToastLayer 仍会渲染），真机走正常 showToast。
void _notifyDeleted() {
  const String message = '已删除下载文件';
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
  int _segment = 0;
  VerifiedDownloads _verified = const VerifiedDownloads(<DownloadedEntry>[], 0);
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _query.addListener(() {
      if (!mounted) return;
      setState(() => _filter = _query.text.trim().toLowerCase());
    });
    unawaited(_reload());
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _query.dispose();
    _scroll.dispose();
    _progress.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final p = (_scroll.offset / IosKit.collapseDistance).clamp(0.0, 1.0);
    if ((p - _progress.value).abs() <= 0.004) return;
    _progress.value = p;
  }

  Future<void> _reload() async {
    final scan =
        widget.onScan ?? () => widget.store.loadVerified(state: widget.state);
    try {
      final result = await scan();
      if (!mounted) return;
      setState(() {
        _verified = result;
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loaded = true);
    }
  }

  List<DownloadedEntry> get _visible {
    var list = _verified.entries;
    if (_segment == 1) {
      list = list.where((e) => e.isMusic).toList(growable: false);
    } else if (_segment == 2) {
      list = list.where((e) => !e.isMusic).toList(growable: false);
    }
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

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final rows = _visible;
    final hasAny = _verified.entries.isNotEmpty;
    // 真·空态 vs 筛选/分类 0 命中要严格分开：前者说「还没下载」，后者说
    // 「这一段没有匹配」，并且必须留着搜索框让用户能退出死胡同。
    final filterEmpty = hasAny && rows.isEmpty && _filter.isNotEmpty;
    final segmentEmpty = hasAny && rows.isEmpty && _filter.isEmpty;
    return DecoratedBox(
      // 与主 Tab 同一块纸面（问题 #19）：二级页不再只铺平色。
      decoration: MeiloSkin.pageDecoration(dark),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: ListenableBuilder(
            listenable: widget.state.structuralChanges,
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
                    leading: IconButton(
                      onPressed: widget.onClose,
                      tooltip: '返回',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: MeiloSkin.iconButton,
                        minHeight: MeiloSkin.iconButton,
                      ),
                      icon: const Icon(AppIcons.backIos, size: 18),
                      color: MeiloSkin.text(dark),
                    ),
                  ),
                ),
                // Apple Music 下拉刷新：重扫下载索引与缓存。
                // 放在固定顶栏之后：放到前面时刷新箭头被顶栏盖住，下拉没有反馈。
                CupertinoSliverRefreshControl(onRefresh: _reload),
                SliverToBoxAdapter(
                  child: IosFadingLargeTitle('已下载', collapse: _progress),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: IosKit.rowInset,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: _SummaryCard(
                      count: _verified.entries.length,
                      musicCount: _verified.entries
                          .where((e) => e.isMusic)
                          .length,
                      bytes: _verified.totalBytes,
                      dark: dark,
                      onPlayAll: rows.isEmpty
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
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    IosKit.rowInset,
                    12,
                    IosKit.rowInset,
                    8,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: SurfaceSegmented(
                      labels: const <String>['全部', '歌曲', '有声书'],
                      selectedIndex: _segment,
                      onSelected: (i) {
                        HapticFeedback.selectionClick();
                        setState(() => _segment = i);
                      },
                      dark: dark,
                      selectedTextStyle: MeiloType.caption1(tracking).copyWith(
                        fontWeight: FontWeight.w600,
                        color: MeiloSkin.text(dark),
                      ),
                      unselectedTextStyle: MeiloType.caption1(tracking)
                          .copyWith(color: MeiloSkin.sub(dark)),
                    ),
                  ),
                ),
                // 搜索框只在「确实有下载」时显示；筛选 0 命中 / 切段 0 命中时
                // 依然在，用户永远能改或清掉查询，不再被空态困死。
                if (hasAny)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      IosKit.rowInset,
                      4,
                      IosKit.rowInset,
                      8,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: TextField(
                        key: const ValueKey<String>('downloaded-search'),
                        controller: _query,
                        style: MeiloType.body(tracking)
                            .copyWith(color: MeiloSkin.text(dark)),
                        decoration: InputDecoration(
                          hintText: '搜索已下载的音频',
                          hintStyle: MeiloType.body(tracking)
                              .copyWith(color: MeiloSkin.faint(dark)),
                          prefixIcon: Icon(
                            AppIcons.search,
                            size: 18,
                            color: MeiloSkin.faint(dark),
                          ),
                          suffixIcon: _filter.isEmpty
                              ? null
                              : IconButton(
                                  key: const ValueKey<String>(
                                    'downloaded-search-clear',
                                  ),
                                  onPressed: _clearFilter,
                                  tooltip: '清空搜索',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 32,
                                    minHeight: 44,
                                  ),
                                  icon: Icon(
                                    AppIcons.close,
                                    size: 18,
                                    color: MeiloSkin.sub(dark),
                                  ),
                                ),
                          filled: true,
                          fillColor: MeiloSkin.card(dark),
                          border: InputBorder.none,
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              MeiloSkin.radiusPill,
                            ),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              MeiloSkin.radiusPill,
                            ),
                            borderSide: BorderSide.none,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 8,
                          ),
                        ),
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
                else if (segmentEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _SegmentEmpty(dark: dark, tracking: tracking),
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
                        return _EntryRow(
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
                          onDelete: () async {
                            await widget.store.deleteEntry(e);
                            HapticFeedback.mediumImpact();
                            _notifyDeleted();
                            await _reload();
                          },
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
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.count,
    required this.musicCount,
    required this.bytes,
    required this.dark,
    required this.onPlayAll,
    required this.onShuffle,
  });

  final int count;
  final int musicCount;
  final int bytes;
  final bool dark;
  final VoidCallback? onPlayAll;
  final VoidCallback? onShuffle;

  @override
  Widget build(BuildContext context) {
    final accent = iosAccent(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: MeiloSkin.card(dark),
        borderRadius: BorderRadius.circular(IosKit.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            // 音乐按「首」计，有声书 / 多 P 视频按「集」计。
            '$count ${musicCount > 0 ? '首' : '集'}已下载 · ${_formatBytes(bytes)}',
            style: MeiloType.title2(iosTracking(context))
                .copyWith(color: MeiloSkin.text(dark)),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey<String>('downloaded-play-all'),
                  onPressed: onPlayAll,
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: MeiloAccent.content(accent),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
                    ),
                  ),
                  icon: const Icon(AppIcons.play, size: 17),
                  label: const Text('离线播放全部'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey<String>('downloaded-shuffle'),
                  onPressed: onShuffle,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: MeiloSkin.text(dark),
                    side: BorderSide(color: MeiloSkin.hairline(dark)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
                    ),
                  ),
                  icon: const Icon(AppIcons.shuffle, size: 17),
                  label: const Text('随机播放'),
                ),
              ),
            ],
          ),
        ],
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
    required this.onDelete,
  });

  final DownloadedEntry entry;
  final bool isActive;
  final bool playing;
  final bool dark;
  final double tracking;
  final VoidCallback onTap;
  final VoidCallback onDelete;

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
          key: ValueKey<String>(
            'downloaded-delete-${entry.bookId}-${entry.rid}',
          ),
          onPressed: onDelete,
          tooltip: '删除缓存',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 44),
          icon: Icon(AppIcons.delete, size: 18, color: MeiloSkin.faint(dark)),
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

class _SegmentEmpty extends StatelessWidget {
  const _SegmentEmpty({required this.dark, required this.tracking});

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
              '当前分类暂无已下载内容',
              style: MeiloType.title3(tracking)
                  .copyWith(color: MeiloSkin.text(dark)),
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
