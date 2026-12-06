import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart' show CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../local_music.dart';
import '../music_feed.dart';
import '../models.dart';
import '../queue.dart';
import '../state.dart';
import 'common.dart';
import 'ios/app_icons.dart';
import 'ios/context_menu.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';
import 'ios/swipe_track_row.dart';
import 'toast.dart';

/// 从一份曲目列表产出随机播放顺序（Fisher–Yates，原列表不变）。
/// 传入固定种子的 [Random] 可让测试复现同一顺序。
@visibleForTesting
List<LocalTrack> shuffledLocalTracks(
  List<LocalTrack> tracks, {
  Random? random,
}) {
  final out = List<LocalTrack>.of(tracks);
  final rng = random ?? Random();
  for (var i = out.length - 1; i > 0; i--) {
    final j = rng.nextInt(i + 1);
    final tmp = out[i];
    out[i] = out[j];
    out[j] = tmp;
  }
  return out;
}

/// 「本地音乐」二级页。
///
/// 视觉口径与 [MusicListPage] 一致：不透明页底、62dp 常驻顶栏、34dp 大标题、
/// 从文字左缘起画的发丝分隔线；没有玻璃、没有散色。扫描与导入由外部注入，
/// 这样单测可以完全不碰 Android 通道。
class LocalMusicPage extends StatefulWidget {
  const LocalMusicPage({
    super.key,
    required this.store,
    required this.state,
    required this.onClose,
    required this.onPlayTracks,
    this.onScan,
    this.onImport,
  });

  final LocalMusicStore store;
  final AppState state;
  final VoidCallback onClose;

  /// 把整份本地列表收编、排队列并起播。主壳负责接 PlayerService。
  final Future<void> Function(List<LocalTrack> tracks, int startIndex)?
  onPlayTracks;

  /// 扫描入口。给了就调它，否则走 store.scan()。
  final Future<void> Function()? onScan;

  /// 导入入口。传 null 时只显示扫描按钮；主壳注入 file_picker 实现。
  final Future<void> Function()? onImport;

  @override
  State<LocalMusicPage> createState() => _LocalMusicPageState();
}

class _LocalMusicPageState extends State<LocalMusicPage> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);
  final TextEditingController _query = TextEditingController();
  String _filter = '';
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _query.addListener(() {
      if (!mounted) return;
      setState(() => _filter = _query.text.trim().toLowerCase());
    });
    unawaited(widget.store.load());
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

  List<LocalTrack> get _visible {
    final all = widget.store.tracks;
    if (_filter.isEmpty) return all;
    return all
        .where(
          (t) =>
              t.title.toLowerCase().contains(_filter) ||
              t.artist.toLowerCase().contains(_filter) ||
              t.album.toLowerCase().contains(_filter),
        )
        .toList(growable: false);
  }

  Future<void> _scan() async {
    final scan = widget.onScan ?? widget.store.scan;
    await scan();
  }

  Future<void> _import() async {
    final cb = widget.onImport;
    if (cb == null || _importing) return;
    setState(() => _importing = true);
    try {
      await cb();
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  /// 下拉刷新：重读本机曲库（不主动触发整盘扫描，扫描仍走顶栏按钮）。
  Future<void> _refresh() => widget.store.load();

  Future<void> _play(LocalTrack track, List<LocalTrack> list) async {
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();
    final play = widget.onPlayTracks;
    if (play == null) return;
    final at = list.indexWhere((t) => t.id == track.id);
    await play(list, at < 0 ? 0 : at);
  }

  Future<void> _shuffle(List<LocalTrack> list) async {
    if (list.isEmpty) return;
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();
    final play = widget.onPlayTracks;
    if (play == null) return;
    // 真的打乱列表再播，从 0 起播 —— 不再只换个随机起点播原顺序。
    final shuffled = shuffledLocalTracks(list);
    await play(shuffled, 0);
  }

  void _clearFilter() {
    HapticFeedback.selectionClick();
    _query.clear();
    FocusScope.of(context).unfocus();
  }

  /// 右滑「下一首播放」：本地曲目自己就能造一份单集 BookAudio。
  void _queueNext(LocalTrack track, {required bool next}) {
    HapticFeedback.selectionClick();
    final book = track.toBookAudio();
    widget.state.adoptMany(<BookAudio>[book]);
    final item = QueueItem(book.id, 1);
    if (next) {
      widget.state.queue.insertNext(item);
      showToast('已设为下一首播放');
    } else {
      widget.state.queue.append(item);
      showToast('已添加到待播队列');
    }
  }

  /// 行尾 `⋯` 与长按共用的 Apple Music 菜单。
  Future<void> _showTrackMenu(
    BuildContext anchor,
    LocalTrack track,
    List<LocalTrack> list,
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
        coverUrl: '',
        title: track.title.isEmpty ? '未命名' : track.title,
        subtitle: track.artist.isEmpty ? null : track.artist,
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: '播放',
          icon: AppIcons.play,
          onTap: () => unawaited(_play(track, list)),
        ),
        IosContextAction(
          label: '下一首播放',
          icon: AppIcons.queue,
          onTap: () => _queueNext(track, next: true),
        ),
        IosContextAction(
          label: '添加到队列末尾',
          icon: AppIcons.listBulleted,
          onTap: () => _queueNext(track, next: false),
        ),
        IosContextAction(
          label: '从曲库移除',
          icon: AppIcons.delete,
          destructive: true,
          onTap: () => unawaited(widget.store.remove(track.id)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    // 列表数据跟随 store，播放高亮跟随 state.structuralChanges —— 两者合并，
    // 保证切歌 / 暂停时行上的封面动画与高亮实时变化。
    final listenable = Listenable.merge(<Listenable>[
      widget.store,
      widget.state.structuralChanges,
    ]);
    return DecoratedBox(
      // 与主 Tab / 其他二级页同一块纸面（问题 #19）。
      decoration: MeiloSkin.pageDecoration(dark),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // 不要 SafeArea 硬截断：顶栏自己包含状态栏，滚动内容延伸到状态栏
        // 下方做自然模糊（Apple Music iOS）。
        body: AnimatedBuilder(
          animation: listenable,
          builder: (context, _) {
            final tracks = _visible;
            final hasAny = widget.store.tracks.isNotEmpty;
            final filterEmpty = hasAny && tracks.isEmpty;
            final topInset = MediaQuery.paddingOf(context).top;
            return CustomScrollView(
              controller: _scroll,
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: <Widget>[
                SliverPersistentHeader(
                  pinned: true,
                  delegate: IosTopBarDelegate(
                    progress: _progress,
                    title: '本地音乐',
                    dark: dark,
                    includeStatusBar: true,
                    statusBarInset: topInset,
                    leading: IosBackButton(
                      label: '资料库',
                      onPressed: widget.onClose,
                    ),
                    actions: <Widget>[
                      IconButton(
                        key: const ValueKey<String>('local-music-scan-btn'),
                        onPressed: widget.store.scanning ? null : _scan,
                        tooltip: '扫描',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: MeiloSkin.iconButton,
                          minHeight: MeiloSkin.iconButton,
                        ),
                        // 扫描口用刷新/重扫图标（放大镜是「搜索」，语义不对）。
                        icon: Icon(
                          AppIcons.refresh,
                          size: 20,
                          color: iosAccent(context),
                        ),
                      ),
                      if (widget.onImport != null)
                        IconButton(
                          key: const ValueKey<String>('local-music-import-btn'),
                          onPressed: _importing ? null : _import,
                          tooltip: '选文件夹/文件',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: MeiloSkin.iconButton,
                            minHeight: MeiloSkin.iconButton,
                          ),
                          icon: Icon(
                            AppIcons.folderMusic,
                            size: 20,
                            color: _importing
                                ? MeiloSkin.faint(dark)
                                : iosAccent(context),
                          ),
                        ),
                    ],
                  ),
                ),
                // Apple Music 下拉刷新：重读本机曲库。放在固定顶栏**之后**，
                // 否则刷新指示器会被顶栏盖住，下拉时看不到任何反馈。
                CupertinoSliverRefreshControl(onRefresh: _refresh),
                SliverToBoxAdapter(
                  child: IosFadingLargeTitle('本地音乐', collapse: _progress),
                ),
                // 搜索框：只要曲库里有歌就显示，哪怕当前筛选 0 命中；
                // 这样用户永远能改 / 清掉查询，不再被「未扫描到」空态困死。
                if (hasAny) ...<Widget>[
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
                        placeholder: '搜索歌名 / 歌手 / 专辑',
                        onChanged: (_) {},
                        onCancel: _clearFilter,
                        textFieldKey: const ValueKey<String>(
                          'local-music-search',
                        ),
                        clearKey: const ValueKey<String>(
                          'local-music-search-clear',
                        ),
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      IosKit.rowInset,
                      0,
                      IosKit.rowInset,
                      12,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: IosPlayShuffleButtons(
                        playKey: const ValueKey<String>('local-播放'),
                        shuffleKey: const ValueKey<String>('local-随机播放'),
                        onPlay: tracks.isEmpty
                            ? null
                            : () => unawaited(_play(tracks.first, tracks)),
                        onShuffle: tracks.isEmpty
                            ? null
                            : () => unawaited(_shuffle(tracks)),
                      ),
                    ),
                  ),
                  if (widget.store.permissionDenied ||
                      (widget.store.lastError != null &&
                          widget.store.lastError!.isNotEmpty))
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        IosKit.rowInset,
                        0,
                        IosKit.rowInset,
                        12,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: _ScanErrorBanner(
                          dark: dark,
                          tracking: tracking,
                          denied: widget.store.permissionDenied,
                          error: widget.store.lastError,
                          scanning: widget.store.scanning,
                          onRetry: _scan,
                        ),
                      ),
                    ),
                ],
                if (!hasAny)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _EmptyState(
                      dark: dark,
                      scanning: widget.store.scanning,
                      denied: widget.store.permissionDenied,
                      error: widget.store.lastError,
                      onScan: _scan,
                    ),
                  )
                else if (filterEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _FilterEmpty(
                      dark: dark,
                      tracking: tracking,
                      onClear: _clearFilter,
                    ),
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
                      itemCount: tracks.length,
                      itemBuilder: (context, i) {
                        final t = tracks[i];
                        return Builder(
                          builder: (rowContext) => AppleSwipeTrackRow(
                            key: ValueKey<String>('local-swipe-${t.id}'),
                            // 右滑 = 下一首播放；左滑 = 从曲库移除。
                            onPlayNext: () => _queueNext(t, next: true),
                            onPlayLast: () => _queueNext(t, next: false),
                            onRemove: () =>
                                unawaited(widget.store.remove(t.id)),
                            onLongPress: () => unawaited(
                              _showTrackMenu(rowContext, t, tracks, dark),
                            ),
                            child: _TrackRow(
                              key: ValueKey<String>('local-${t.id}'),
                              track: t,
                              isActive:
                                  isActiveMusicTrack(
                                    widget.state,
                                    song: MusicSong(
                                      id: 0,
                                      name: t.title,
                                      artist: t.artist,
                                      seconds: t.durationSec,
                                      rid: LocalTrack.localRidFor(t.id),
                                    ),
                                  ) ||
                                  isActiveMusicTrack(
                                    widget.state,
                                    bookId: LocalTrack.localRidFor(t.id),
                                  ),
                              playing: widget.state.playing,
                              dark: dark,
                              tracking: tracking,
                              onTap: () => unawaited(_play(t, tracks)),
                              onMore: () => unawaited(
                                _showTrackMenu(rowContext, t, tracks, dark),
                              ),
                            ),
                          ),
                        );
                      },
                      separatorBuilder: (_, _) => Padding(
                        padding: const EdgeInsets.only(left: 52),
                        child: SizedBox(
                          height: IosKit.hairline,
                          child: ColoredBox(color: MeiloSkin.hairline(dark)),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({
    super.key,
    required this.track,
    required this.isActive,
    required this.playing,
    required this.dark,
    required this.tracking,
    required this.onTap,
    required this.onMore,
  });

  final LocalTrack track;
  final bool isActive;
  final bool playing;
  final bool dark;
  final double tracking;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final detail = <String>[
      if (track.artist.isNotEmpty) track.artist,
      if (track.album.isNotEmpty) track.album,
      if (track.durationSec > 0) _duration(track.durationSec),
      if (track.sizeBytes > 0) _bytes(track.sizeBytes),
    ].join(' · ');
    return Row(
      children: <Widget>[
        // 封面同属播放热区：点封面也应该起播，不能只有文字能点。
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 52,
            child: PlayingCoverOverlay(
              isActive: isActive,
              playing: playing,
              borderRadius: MeiloSkin.radiusRowCover,
              child: Center(
                child: Icon(
                  AppIcons.musicNote,
                  size: 22,
                  color: iosAccent(context),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: IosKit.iconGap),
        Expanded(
          child: Pressable(
            onTap: onTap,
            builder: (context, pressed) => AnimatedOpacity(
              opacity: pressed ? 0.6 : 1.0,
              duration: const Duration(milliseconds: 90),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      track.title.isEmpty ? '未命名' : track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeiloType.headline(tracking)
                          .copyWith(color: MeiloSkin.text(dark)),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail.isEmpty ? '本地音频' : detail,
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
        ),
        IconButton(
          key: ValueKey<String>('local-more-${track.id}'),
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
    required this.onClear,
  });

  final bool dark;
  final double tracking;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Center(
      key: const ValueKey<String>('local-music-filter-empty'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(AppIcons.magnifierOff, size: 48, color: MeiloSkin.faint(dark)),
            const SizedBox(height: 16),
            Text(
              '没有找到匹配的本地歌曲',
              style: MeiloType.title3(tracking)
                  .copyWith(color: MeiloSkin.text(dark)),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const ValueKey<String>('local-music-filter-clear'),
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

class _ScanErrorBanner extends StatelessWidget {
  const _ScanErrorBanner({
    required this.dark,
    required this.tracking,
    required this.denied,
    required this.error,
    required this.scanning,
    required this.onRetry,
  });

  final bool dark;
  final double tracking;
  final bool denied;
  final String? error;
  final bool scanning;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final title = denied ? '需要存储/音频读取权限' : '扫描本地音乐失败';
    final detail = denied
        ? (error != null && error!.isNotEmpty
              ? error!
              : '请在系统设置里允许读取音频后再扫描。')
        : (error ?? '');
    return Container(
      key: const ValueKey<String>('local-music-error-banner'),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: MeiloSkin.card(dark),
        borderRadius: BorderRadius.circular(IosKit.cardRadius),
        border: Border.all(
          color: MeiloSkin.destructive(dark).withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            AppIcons.cloudOff,
            size: 18,
            color: MeiloSkin.destructive(dark),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  title,
                  style: MeiloType.footnote(tracking).copyWith(
                    color: MeiloSkin.text(dark),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (detail.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MeiloType.caption1(tracking)
                        .copyWith(color: MeiloSkin.sub(dark)),
                  ),
                ],
              ],
            ),
          ),
          TextButton(
            key: const ValueKey<String>('local-music-error-retry'),
            onPressed: scanning ? null : onRetry,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              scanning ? '扫描中' : '重试',
              style: MeiloType.footnote(tracking).copyWith(
                color: iosAccent(context),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.dark,
    required this.scanning,
    required this.denied,
    required this.error,
    required this.onScan,
  });

  final bool dark;
  final bool scanning;
  final bool denied;
  final String? error;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final title = denied ? '需要存储/音频读取权限' : '未扫描到本地歌曲';
    final message = denied
        ? '请在系统设置里允许读取音频，再回来扫描。'
        : '点下面的按钮扫描本机音乐，或选一个文件夹/文件导入。';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(AppIcons.musicNote, size: 52, color: MeiloSkin.faint(dark)),
            const SizedBox(height: 16),
            Text(
              title,
              style: MeiloType.title3(iosTracking(context))
                  .copyWith(color: MeiloSkin.text(dark)),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: MeiloType.footnote(iosTracking(context))
                  .copyWith(color: MeiloSkin.sub(dark)),
            ),
            if (error != null && error!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                error!,
                textAlign: TextAlign.center,
                style: MeiloType.footnote(iosTracking(context))
                    .copyWith(color: MeiloSkin.sub(dark)),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              key: const ValueKey<String>('local-music-empty-scan'),
              onPressed: scanning ? null : onScan,
              style: FilledButton.styleFrom(
                backgroundColor: iosAccent(context),
                foregroundColor: MeiloAccent.content(iosAccent(context)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
                ),
              ),
              icon: const Icon(AppIcons.refresh, size: 18),
              label: Text(scanning ? '正在扫描…' : '扫描本机音乐'),
            ),
          ],
        ),
      ),
    );
  }
}

String _duration(int seconds) {
  final m = seconds ~/ 60;
  final s = seconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

String _bytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
