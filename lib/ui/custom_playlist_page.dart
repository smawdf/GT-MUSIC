/// 自建歌单详情：Apple Music 版式（封面取色顶区 + 1:1 圆角封面 + 播放/随机 +
/// 分组曲目卡）。与远端歌单页同一条起播链路，只是数据来自本机而不是源站。
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart'
    show
        CupertinoAlertDialog,
        CupertinoDialogAction,
        CupertinoPageRoute,
        CupertinoTextField,
        showCupertinoDialog;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../core/skin_controller.dart';
import '../custom_playlist_store.dart';
import '../music_book.dart';
import '../music_feed.dart';
import '../music_platform.dart';
import '../models.dart';
import '../palette.dart';
import '../queue.dart';
import '../song_queue.dart';
import '../state.dart';
import 'common.dart';
import 'confirm_sheet.dart';
import 'detail_loading_skeleton.dart';
import 'detail_scroll_header.dart';
import 'ios/app_icons.dart';
import 'ios/context_menu.dart';
import 'ios/kit.dart';
import 'ios/swipe_track_row.dart';
import 'playlist_filter_bar.dart';
import 'tint_face.dart';
import 'toast.dart';

/// 打开一张自建歌单。
///
/// 用 Navigator 压页而不是主壳的层栈：自建歌单是「库 → 列表 → 详情」这条普通
/// 二级链的一节，系统返回键一路退回去最顺；页面自己铺满不透明底，不会漏缝。
Future<void> openCustomPlaylist(
  BuildContext context, {
  required String playlistId,
  required AppState state,
  required Future<void> Function(String bookId) onOpenBook,
}) {
  return Navigator.of(context).push<void>(
    CupertinoPageRoute<void>(
      builder: (_) => CustomPlaylistPage(
        playlistId: playlistId,
        state: state,
        onOpenBook: onOpenBook,
      ),
    ),
  );
}

class CustomPlaylistPage extends StatefulWidget {
  const CustomPlaylistPage({
    super.key,
    required this.playlistId,
    required this.state,
    required this.onOpenBook,
    this.onClose,
  });

  final String playlistId;
  final AppState state;
  final Future<void> Function(String bookId) onOpenBook;

  /// 有宿主层栈时由宿主传返回回调；Navigator 推页场景留空，沿用系统返回。
  final VoidCallback? onClose;

  @override
  State<CustomPlaylistPage> createState() => _CustomPlaylistPageState();
}

class _CustomPlaylistPageState extends State<CustomPlaylistPage> {
  CustomPlaylist? _playlist;
  bool _busy = false;
  bool _editing = false;
  bool _loading = true;

  /// 滚动折叠与封面过拽的单一数据源，与专辑页 / 远端歌单页同一套。
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0.0);

  /// 歌单内查找与排序。编辑（拖拽重排）态下隐藏并按原始顺序渲染，避免下标错位。
  String _query = '';
  PlaylistSortMode _sortMode = PlaylistSortMode.defaultOrder;

  Color _tint = TintFace.fallback;

  TintFace get _face => TintFace(_tint);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    CustomPlaylistStore.revision.addListener(_reload);
    _load();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final next = _scroll.offset.clamp(-120.0, 340.0).toDouble();
    final prev = _scrollOffset.value;
    final atEdge = next <= -120.0 || next == 0.0 || next >= 340.0;
    if (!atEdge && (next - prev).abs() < 0.5) return;
    if (next == prev) return;
    _scrollOffset.value = next;
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _scrollOffset.dispose();
    CustomPlaylistStore.revision.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) _load();
  }

  /// 层栈里要收口到宿主；独立推页时仍走 Navigator。
  void _close() {
    final cb = widget.onClose;
    if (cb != null) {
      cb();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _load() async {
    final pl = await CustomPlaylistStore.byId(widget.playlistId);
    if (!mounted) return;
    setState(() {
      _playlist = pl;
      _loading = false;
      if (pl == null || pl.songs.isEmpty) {
        _editing = false;
      }
    });
    if (pl == null || !Navigator.of(context).mounted) return;
    // 删歌/换封面后封面可能变，取色跟着重来一次；取不到色保持兜底。
    if (pl.cover.isEmpty) return;
    try {
      final c = await CoverArtSampler.dominant(pl.cover);
      if (mounted && c != null) setState(() => _tint = c);
    } catch (_) {
      // 取色失败不影响页面。
    }
  }

  Future<void> _play(MusicSong song) async {
    final pl = _playlist;
    if (_busy || pl == null || song.source == MusicPlatform.migu) {
      if (pl != null && song.source == MusicPlatform.migu) {
        showToast('咪咕没有试听地址');
      }
      return;
    }
    setState(() => _busy = true);
    try {
      // 整张歌单入队、指针落在点的那首：与 song_queue.dart / music_playlist.dart
      // 同一口径，否则放完一首就没有下一首。
      enqueueSongs(widget.state, pl.songs, song);
      await widget.onOpenBook(musicBook(song).id);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _playAll({bool shuffle = false}) async {
    final songs = _playlist?.songs;
    if (songs == null || songs.isEmpty) return;
    if (shuffle) {
      // 真随机：整张歌单打乱后入队，从打乱后的第 0 首起播。
      // 之前只随机选了一首再走 _play(picked)，队列仍是原顺序、shuffle=false，
      // -random 只影响了第一首，剩下的播放顺序完全没变。
      final ordered = [...songs]..shuffle(math.Random());
      final first = ordered.first;
      if (first.source == MusicPlatform.migu) {
        showToast('咪咕没有试听地址');
        return;
      }
      if (_busy) return;
      setState(() => _busy = true);
      try {
        final books = [for (final s in ordered) musicBook(s)];
        widget.state.setMusicSeed(books);
        widget.state.adoptMany(books);
        widget.state.queue.setList(
          [for (final b in books) QueueItem(b.id, 1)],
          startAt: 0,
          shuffle: true,
        );
        await widget.onOpenBook(books.first.id);
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    if (widget.state.queue.shuffle) {
      widget.state.queue.toggleShuffle();
    }
    await _play(songs.first);
  }

  Future<void> _removeSong(MusicSong song) async {
    // 与入单时同一个键：[CustomPlaylistStore.addSong] 记的是 [MusicSong.playRid]
    // （酷我那批曲目在这里会补上 `kw:` 前缀），拿裸 rid 删会「点了移除没反应」。
    await CustomPlaylistStore.removeSong(
      widget.playlistId,
      song.playRid.isNotEmpty ? song.playRid : song.rid,
    );
    if (mounted) showToast('已从歌单移除 · ${song.name}');
  }

  /// 单曲入队：与歌单页 / 专辑页同一口径，先收编进内存库再决定插到哪。
  void _queueSong(MusicSong song, {required bool next}) {
    final book = musicBook(song);
    widget.state.adoptMany(<BookAudio>[book]);
    final item = QueueItem(book.id, 1);
    if (next) {
      widget.state.queue.insertNext(item);
      showToast('下一首播放 · ${song.name}');
    } else {
      widget.state.queue.append(item);
      showToast('已加入播放队列 · ${song.name}');
    }
  }

  /// 曲目行长按：悬浮预览 + 毛玻璃菜单。「移除」是破坏性动作。
  Future<void> _showSongContextMenu(BuildContext anchor, MusicSong song) async {
    final RenderBox? box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final Rect anchorRect = box.localToGlobal(Offset.zero) & box.size;

    final actions = <IosContextAction>[
      IosContextAction(
        label: '下一首播放',
        icon: AppIcons.play,
        onTap: () => _queueSong(song, next: true),
      ),
      IosContextAction(
        label: '加入队列',
        icon: AppIcons.queue,
        onTap: () => _queueSong(song, next: false),
      ),
      IosContextAction(
        label: '从歌单移除',
        icon: AppIcons.delete,
        destructive: true,
        onTap: () => _removeSong(song),
      ),
    ];

    await showIosContextMenu(
      context: context,
      dark: true,
      anchorRect: anchorRect,
      preview: IosContextPreviewCard(
        dark: true,
        coverUrl: song.cover,
        title: song.name,
        subtitle: song.subtitleCompact.isEmpty ? null : song.subtitleCompact,
      ),
      actions: actions,
    );
  }

  Future<void> _rename() async {
    final pl = _playlist;
    if (pl == null) return;
    final name = await showCupertinoDialog<String>(
      context: context,
      builder: (ctx) => _NameDialog(initial: pl.name, title: '重命名歌单'),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    await CustomPlaylistStore.rename(pl.id, name.trim());
    if (mounted) showToast('已重命名为「${name.trim()}」');
  }

  Future<void> _delete() async {
    final pl = _playlist;
    if (pl == null) return;
    final ok = await confirmDestructive(
      context,
      title: '删除歌单',
      message: '「${pl.name}」和里面的 ${pl.trackCount} 首歌会从本机移除',
      action: '删除歌单',
    );
    if (!ok || !mounted) return;
    await CustomPlaylistStore.delete(pl.id);
    if (mounted) {
      _close();
      showToast('已删除「${pl.name}」');
    }
  }

  /// 为拖拽列表生成不含下标的稳定唯一 key；即使歌单里出现重复曲目，
  /// 也按同曲出现次序区分，避免拖拽换位时触发整行销毁回弹。
  List<String> _reorderKeys(List<MusicSong> songs) {
    final counts = <String, int>{};
    return <String>[
      for (final s in songs)
        () {
          final base = s.playRid.isNotEmpty
              ? s.playRid
              : '${s.source.id}:${s.id}:${s.name}:${s.artist}';
          final occ = counts[base] ?? 0;
          counts[base] = occ + 1;
          return occ == 0 ? 'reorder-$base' : 'reorder-$base#$occ';
        }(),
    ];
  }

  void _onReorderSong(int oldIndex, int newIndex) {
    final current = _playlist;
    if (current == null ||
        oldIndex < 0 ||
        oldIndex >= current.songs.length ||
        newIndex < 0 ||
        newIndex >= current.songs.length ||
        oldIndex == newIndex) {
      return;
    }
    final nextSongs = List<MusicSong>.of(current.songs);
    final moved = nextSongs.removeAt(oldIndex);
    nextSongs.insert(newIndex, moved);
    setState(() {
      // CustomPlaylist 的全部构造字段（id/name/description/songs/createdAtMs/
      // updatedAtMs）都保留；cover 是从 songs 派生的 getter，随排序自动保留。
      _playlist = CustomPlaylist(
        id: current.id,
        name: current.name,
        description: current.description,
        songs: nextSongs,
        createdAtMs: current.createdAtMs,
        updatedAtMs: current.updatedAtMs,
      );
    });
    unawaited(
      CustomPlaylistStore.reorderSong(
        widget.playlistId,
        oldIndex,
        newIndex,
      ).catchError((_) {
        if (mounted) unawaited(_load());
        return false;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pl = _playlist;
    final songs = pl?.songs ?? const <MusicSong>[];
    final reorderKeys = _editing ? _reorderKeys(songs) : const <String>[];
    final shown = _editing ? songs : visibleSongs(songs, _query, _sortMode);
    final size = MediaQuery.sizeOf(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final side = math.min(size.width * 0.62, 260.0);
    final theme = Theme.of(context).copyWith(brightness: Brightness.dark);
    const overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarIconBrightness: Brightness.light,
    );
    return Theme(
      data: theme,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlayStyle,
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: _tint),
          duration: Motion.of(context, const Duration(milliseconds: 420)),
          curve: Curves.easeOutCubic,
          builder: (context, animatedTint, child) => DecoratedBox(
            decoration: BoxDecoration(
              color: MeiloSkin.page(true),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                // 采到的封面主色经 ColorTween 平滑过渡，不再一帧跳变。
                colors: TintFace(animatedTint ?? _tint).page,
                stops: const <double>[0.0, 0.55, 1.0],
              ),
            ),
            child: child,
          ),
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: RepaintBoundary(
                  child: _loading
                    ? DetailLoadingSkeleton(
                        coverUrl: pl?.cover ?? '',
                        title: pl?.name ?? '自建歌单',
                        subtitle: '自建歌单',
                        topInset: topInset,
                        coverSize: side,
                        headerTitleSize: 26,
                        headerTitleLineHeight: 32,
                        headerHorizontal: 28,
                        // 动作区只剩「播放 / 随机播放」双胶囊。
                        hasCompactAction: false,
                      )
                    : pl == null
                    ? Center(
                        child: IosEmpty(
                          icon: AppIcons.playlistPlay,
                          title: '这张歌单已经不在了',
                          message: '返回音乐库看看别的歌单',
                        ),
                      )
                    : CustomScrollView(
                        controller: _scroll,
                        scrollCacheExtent: const ScrollCacheExtent.pixels(500),
                        physics: const BouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        slivers: <Widget>[
                          SliverPadding(
                            padding: EdgeInsets.only(top: topInset + 14),
                            sliver: SliverList.list(
                              children: <Widget>[
                                ValueListenableBuilder<double>(
                                  valueListenable: _scrollOffset,
                                  builder: (context, offset, _) {
                                    final reduced = Motion.reduced(context);
                                    return Transform.scale(
                                      key: const ValueKey(
                                        'custom-playlist-cover-overscroll',
                                      ),
                                      scale: reduced
                                          ? 1.0
                                          : detailCoverOverscrollScale(offset),
                                      alignment: Alignment.bottomCenter,
                                      child: Center(
                                        child: PlaylistMosaicCover(
                                          covers: pl.mosaicCovers,
                                          size: side,
                                          radius: 14,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                const SizedBox(height: 22),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 28,
                                  ),
                                  child: Text(
                                    pl.name.isEmpty ? '未命名歌单' : pl.name,
                                    textAlign: TextAlign.center,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: MeiloType.style(
                                      size: 26,
                                      lineHeight: 32,
                                      weight: FontWeight.w700,
                                      color: Colors.white,
                                      tracking: iosTracking(context),
                                    ),
                                  ),
                                ),
                                if (pl.description.trim().isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 28,
                                    ),
                                    child: Text(
                                      pl.description,
                                      textAlign: TextAlign.center,
                                      style:
                                          MeiloType.footnote(
                                            iosTracking(context),
                                          ).copyWith(
                                            color: Colors.white.withValues(
                                              alpha: 0.78,
                                            ),
                                          ),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 6),
                                Text(
                                  '自建歌单 · ${pl.trackCount} 首',
                                  textAlign: TextAlign.center,
                                  style:
                                      MeiloType.footnote(iosTracking(context))
                                          .copyWith(
                                            color: Colors.white.withValues(
                                              alpha: 0.60,
                                            ),
                                          ),
                                ),
                                const SizedBox(height: 20),
                                _actions(pl),
                                const SizedBox(height: 22),
                                IosSectionHeader('曲目 ${pl.trackCount}'),
                                if (pl.songs.isNotEmpty && !_editing) ...[
                                  PlaylistFilterBar(
                                    searchKey: const ValueKey(
                                      'custom-playlist-search-input',
                                    ),
                                    sortKey: const ValueKey(
                                      'custom-playlist-sort-btn',
                                    ),
                                    query: _query,
                                    mode: _sortMode,
                                    onQueryChanged: (v) =>
                                        setState(() => _query = v),
                                    onModeChanged: (m) =>
                                        setState(() => _sortMode = m),
                                  ),
                                  const SizedBox(height: 12),
                                  if (shown.isEmpty)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: MeiloSkin.pagePad,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          IosFooterText('歌单内没有匹配的歌曲'),
                                          const SizedBox(height: 8),
                                          Pressable(
                                            onTap: () => setState(() {
                                              _query = '';
                                              _sortMode =
                                                  PlaylistSortMode.defaultOrder;
                                            }),
                                            builder: (context, pressed) => Text(
                                              '清空筛选',
                                              style:
                                                  MeiloType.footnote(
                                                    iosTracking(context),
                                                  ).copyWith(
                                                    color: Colors.white
                                                        .withValues(
                                                          alpha: pressed
                                                              ? 1
                                                              : 0.72,
                                                        ),
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                                if (pl.songs.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: MeiloSkin.pagePad,
                                    ),
                                    child: IosFooterText(
                                      '暂无歌曲，可在任意曲目的更多菜单中选择「添加到歌单」。',
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (pl.songs.isNotEmpty && shown.isNotEmpty)
                            if (_editing)
                              SliverToBoxAdapter(
                                child: ReorderableListView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  buildDefaultDragHandles: false,
                                  itemCount: songs.length,
                                  // onReorderItem 已把「移除后位移」算进 newIndex。
                                  onReorderItem: _onReorderSong,
                                  itemBuilder: (context, index) => KeyedSubtree(
                                    key: ValueKey<String>(reorderKeys[index]),
                                    child: _songRow(songs, index),
                                  ),
                                ),
                              )
                            else
                              // 无卡片、无外框：与 AlbumPage / MusicPlaylistPage /
                              // ArtistPage 一致的透明通铺列表（行距由 IosListRow 自管）。
                              IosGroupedSliver(
                                dark: true,
                                color: Colors.transparent,
                                dividerColor: Colors.white.withValues(
                                  alpha: 0.10,
                                ),
                                itemCount: shown.length,
                                itemBuilder: (context, index) =>
                                    _songRow(shown, index),
                              ),
                          // 底栏高度是运行时实测的：订阅后换曲 / 迷你条
                          // 出现或消失时，留白立刻跟上。
                          ListenableBuilder(
                            listenable: widget.state.structuralChanges,
                            builder: (context, _) => SliverToBoxAdapter(
                              key: const ValueKey<String>(
                                'custom-playlist-bottom-spacer',
                              ),
                              child: SizedBox(
                                // 常驻底栏（问题 #7）：最后一首不被迷你条遮住。
                                height:
                                    calculateBottomInset(
                                      context,
                                      hasActiveTrack:
                                          widget.state.hasActiveTrack,
                                      measured:
                                          widget.state.bottomClusterHeight,
                                    ) +
                                    24,
                              ),
                            ),
                          ),
                        ],
                      ),
                ),
              ),
              _topBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
    final pl = _playlist;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: DetailScrollTopBar(
        scrollOffset: _scrollOffset,
        topInset: MediaQuery.paddingOf(context).top,
        title: pl == null ? '' : (pl.name.isEmpty ? '未命名歌单' : pl.name),
        titleKey: const ValueKey('custom-playlist-topbar-title'),
        backdropKey: const ValueKey('custom-playlist-topbar-backdrop'),
        tintFace: _face,
        leading: _glassCircle(
          key: const ValueKey<String>('custom-playlist-back'),
          label: '返回',
          icon: AppIcons.playlistBack,
          onTap: _close,
        ),
        trailing: <Widget>[
          if (pl != null)
            // 右上角只留一颗 ⋯：重命名 / 排序整理 / 删除都收进菜单，
            // 不再并排三颗圆钮。
            Builder(
              builder: (menuContext) => _glassCircle(
                key: const ValueKey<String>('custom-playlist-more'),
                label: '更多',
                icon: AppIcons.more,
                onTap: () => unawaited(_showPlaylistMenu(menuContext)),
              ),
            ),
        ],
      ),
    );
  }

  /// 歌单级「⋯」菜单：重命名、排序 / 整理歌曲、删除歌单。
  Future<void> _showPlaylistMenu(BuildContext anchor) async {
    final pl = _playlist;
    if (pl == null) return;
    final box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final dark = iosIsDark(context);
    await showIosContextMenu(
      context: context,
      dark: dark,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      preview: IosContextPreviewCard(
        dark: dark,
        coverUrl: pl.cover,
        title: pl.name.isEmpty ? '未命名歌单' : pl.name,
        subtitle: '自建歌单 · ${pl.trackCount} 首',
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: '重命名歌单',
          icon: AppIcons.edit,
          onTap: () => unawaited(_rename()),
        ),
        IosContextAction(
          label: _editing ? '完成排序' : '整理歌曲',
          icon: _editing ? AppIcons.check : AppIcons.swapVert,
          onTap: () {
            if (_editing) {
              setState(() => _editing = false);
              return;
            }
            if (pl.songs.isEmpty) {
              showToast('歌单里还没有歌');
              return;
            }
            setState(() => _editing = true);
          },
        ),
        IosContextAction(
          label: '删除歌单',
          icon: AppIcons.delete,
          destructive: true,
          onTap: () => unawaited(_delete()),
        ),
      ],
    );
  }

  Widget _glassCircle({
    required Key key,
    required String label,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: Pressable(
        key: key,
        onTap: onTap,
        builder: (context, pressed) => AnimatedScale(
          scale: pressed ? 0.92 : 1,
          duration: Motion.fast,
          child: ClipOval(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: Container(
                width: MeiloSkin.iconButton,
                height: MeiloSkin.iconButton,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black.withValues(alpha: pressed ? 0.34 : 0.24),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.16),
                  ),
                ),
                child: Icon(icon, size: 20, color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Apple Music 双等宽胶囊。整理歌曲收进右上角 ⋯ 菜单，不再多摆一颗圆钮。
  Widget _actions(CustomPlaylist pl) {
    final enabled = pl.songs.isNotEmpty && !_busy;
    return DetailPlayShuffleBar(
      playKey: const ValueKey<String>('custom-playlist-play'),
      shuffleKey: const ValueKey<String>('custom-playlist-shuffle'),
      onPlay: enabled ? () => _playAll() : null,
      onShuffle: enabled ? () => _playAll(shuffle: true) : null,
    );
  }

  Widget _songRow(List<MusicSong> songs, int index) {
    // 行只读结构字段（当前曲 / 播放状态 / 收藏），不依赖播放进度 position。
    return ListenableBuilder(
      listenable: widget.state.structuralChanges,
      builder: (context, _) => _songRowContent(songs, index),
    );
  }

  Widget _songRowContent(List<MusicSong> songs, int index) {
    final song = songs[index];
    final active = isActiveMusicTrack(widget.state, song: song);
    // 长按菜单必须锚在这一行上，而不是整页 State.context —— 后者会让菜单
    // 飘到屏幕中部。Builder 提供行级 BuildContext 给 onLongPress 用。
    Widget row = Builder(
      builder: (rowContext) => IosListRow(
        key: ValueKey<String>('custom-song-${song.rid}'),
        leading: SizedBox(
          width: 44,
          height: 44,
          child: PlayingCoverOverlay(
            isActive: !_editing && active,
            playing: widget.state.playing,
            borderRadius: MeiloSkin.radiusRowCover,
            child: CoverArt(
              url: song.cover,
              size: 44,
              radius: MeiloSkin.radiusRowCover,
            ),
          ),
        ),
        title: song.name,
        // 深色取色底上正在播放行标题统一白色 + 粗体，不依赖 accent。
        titleColor: !_editing && active ? Colors.white : null,
        titleWeight: !_editing && active ? FontWeight.w700 : null,
        subtitle: song.subtitleCompact.isEmpty ? null : song.subtitleCompact,
        subtitleMaxLines: 1,
        trailing: _editing
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ReorderableDragStartListener(
                    index: index,
                    child: Icon(
                      AppIcons.dragHandle,
                      size: 20,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  ),
                  const SizedBox(width: 10),
                  IconButton(
                    onPressed: () => _removeSong(song),
                    tooltip: '移出歌单',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    icon: Icon(AppIcons.delete, size: 18),
                    color: Colors.white.withValues(alpha: 0.7),
                  ),
                ],
              )
            : Text(
                song.lengthLabel,
                style: MeiloType.withTabular(
                  MeiloType.caption1(iosTracking(context))
                      .copyWith(color: Colors.white.withValues(alpha: 0.55)),
                ),
              ),
        onTap: _editing ? null : () => _play(song),
        onLongPress: _editing
            ? null
            : () => _showSongContextMenu(rowContext, song),
      ),
    );
    // 编辑态关闭滑动：ReorderableDragStartListener 的水平试探会和手势竞争。
    // 非编辑态换成全站统一的 Apple 手势：右滑入队、左滑移除。
    row = AppleSwipeTrackRow(
      key: ValueKey<String>('apple-swipe-row-custom-${song.rid}'),
      enabled: !_editing,
      onPlayNext: () => _queueSong(song, next: true),
      onPlayLast: () => _queueSong(song, next: false),
      onRemove: () => _removeSong(song),
      child: row,
    );
    return Container(
      decoration: const BoxDecoration(color: Colors.transparent),
      child: row,
    );
  }
}

/// 重命名用的最小输入框，走与 App 一致的 Ios 墨色。
///
/// 控制器交给 State 持有并在 dispose 时释放：此前 StatelessWidget 每次 build
/// 都 new 一个 controller，父级重建（皮肤切换 / 键盘弹出）会把正在编辑的字
/// 全冲掉，还留下一个永远没人 dispose 的 TextEditingController。
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initial, required this.title});

  final String initial;
  final String title;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    // 品牌强调色：尊重用户当前选中的皮肤色（Subjective 皮肤系统）。
    final accent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    return CupertinoAlertDialog(
      title: Text(widget.title),
      content: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: CupertinoTextField(
          controller: _controller,
          autofocus: true,
          maxLines: 1,
          placeholder: '歌单名称',
          cursorColor: accent,
          textInputAction: TextInputAction.done,
          onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
        ),
      ),
      actions: <Widget>[
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消', style: TextStyle(color: MeiloSkin.sub(dark))),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text('完成', style: TextStyle(color: accent)),
        ),
      ],
    );
  }
}

/// 封面取色的薄封装：失败/无网时返回 null，页面保留兜底底色。
class CoverArtSampler {
  const CoverArtSampler._();

  static Future<Color?> dominant(String url) async {
    try {
      return await CoverSampler.dominantFromUrl(url);
    } catch (_) {
      return null;
    }
  }
}
