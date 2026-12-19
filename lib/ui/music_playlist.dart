import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'ios/app_icons.dart';
import 'ios/context_menu.dart';
import 'ios/nav.dart';
import 'ios/swipe_track_row.dart';

import 'add_to_playlist_sheet.dart';
import 'detail_loading_skeleton.dart';
import 'detail_scroll_header.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../library_playlist.dart';
import '../playlist_pages.dart';
import '../library_store.dart';
import '../music_feed.dart';
import '../models.dart';
import '../music_platform.dart';
import '../music_book.dart';
import '../palette.dart';
import '../queue.dart';
import '../state.dart';
import 'common.dart';
import 'ios/kit.dart';
import 'song_share_sheet.dart';
import 'playlist_filter_bar.dart';
import 'playlist_header.dart';
import 'tint_face.dart';
import 'toast.dart';

/// 把歌单封面换成大图尺寸
@visibleForTesting
String playlistArtworkUrl(String url) {
  if (url.isEmpty) return url;
  if (url.contains('{size}')) {
    url = url.replaceAll('{size}', '800');
  }
  if (url.contains('kugou.com')) {
    url = url
        .replaceAll(RegExp(r'/softhead/\d+/'), '/softhead/800/')
        .replaceAll(RegExp(r'/stdmusic/\d+/'), '/stdmusic/800/');
  }
  if (url.contains('music.126.net')) {
    if (url.contains('param=')) {
      return url.replaceAll(RegExp(r'param=[^&]*'), 'param=800y800');
    }
    return url.contains('?') ? '$url&param=800y800' : '$url?param=800y800';
  }
  if (url.contains('kuwo.cn')) {
    url = secureImageUrl(url);
    if (url.contains('albumcover/')) {
      url = url.replaceAll(RegExp(r'/albumcover/\d+/'), '/albumcover/800/');
    }
  }
  if (url.contains('gtimg.cn') || url.contains('qq.com')) {
    url = url.replaceAll(RegExp(r'T002R\d+x\d+M000'), 'T002R800x800M000');
  }
  return url;
}

/// 歌单 / 榜单详情。
///
/// 音乐模式的两类卡片（推荐歌单、榜单）点进来都是这一页 —— 榜单本来就是网易云
/// 自己的歌单，详情接口同一条（`/api/playlist/detail?id=`，实测一次给 200 首）。
///
/// 行的点击与搜索页同一条链路：先 [AppState.adoptRemote] 把歌塞进内存库，再交给
/// 主壳的 onOpenBook 开播 —— 不另造播放入口。
class MusicPlaylistPage extends StatefulWidget {
  const MusicPlaylistPage({
    super.key,
    required this.playlist,
    required this.state,
    required this.onOpenBook,
    required this.onClose,
    this.fetcher,
    this.pageFetcher,
    this.onDownloadAll,
    this.onAccountFavorite,
  });

  final MusicPlaylist playlist;
  final AppState state;
  final Future<void> Function(String bookId) onOpenBook;
  final VoidCallback onClose;

  /// 整张下载：主壳收下这批曲目后逐个丢进 DownloadManager。
  final void Function(List<MusicSong> songs)? onDownloadAll;

  /// 收藏到网易云账号；null 时不往账号侧同步（本机收藏照旧）。
  final Future<String> Function(int playlistId, bool subscribe)?
  onAccountFavorite;

  /// 只给测试注入：默认打真实接口。
  final Future<List<MusicSong>> Function(MusicPlaylist playlist)? fetcher;

  /// 只给测试注入：第二页起的取数。默认走 [MusicFeed.songsPage]。
  final Future<List<MusicSong>> Function(MusicPlaylist playlist, int offset)?
  pageFetcher;

  @override
  State<MusicPlaylistPage> createState() => _MusicPlaylistPageState();
}

class _MusicPlaylistPageState extends State<MusicPlaylistPage>
    with TickerProviderStateMixin {
  PlaylistPages? _pages;
  ValueListenable<TickerModeData>? _waitingForVisibility;
  List<MusicSong>? get _songs => _pages?.songs;
  String? _error;
  bool _busy = false;
  bool _favorite = false;
  bool _accountBusy = false;
  bool get _moreBusy => _pages?.busy ?? false;
  bool get _pageFailed => _pages?.failed ?? false;
  int get _offset => _pages?.offset ?? 0;
  bool get _hasMore => _pages?.hasMore ?? false;
  bool _downloadingAll = false;
  Timer? _searchTimer;
  bool _expanded = false;
  int _loadGen = 0;

  /// 滚动折叠与封面过拽的单一数据源：控制器写、顶栏与封面读。
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0.0);

  /// 歌单内查找与排序（只看视图，不改 [MusicPlaylist] 的原始曲目顺序）。
  String _query = '';
  PlaylistSortMode _sortMode = PlaylistSortMode.defaultOrder;

  /// 整页底色：从歌单封面抽一颗主色，归一化后铺满整页（与专辑页、歌手页
  /// 同一配方，见 [TintFace]）。抽不到色就用兜底的中性深灰蓝。
  static const Color _tint = TintFace.fallback;

  /// 取色结果只推给头部渐变那一小块：绝不因为一颗颜色 setState 重建 200 行。
  /// 另外把「取色中」推迟到进场动画之后，免得跟 320ms push 抢帧。
  final ValueNotifier<Color?> _tintNotifier = ValueNotifier<Color?>(null);
  Timer? _tintTimer;
  int _tintGen = 0;

  /// visibleSongs 的缓存键：列表对象/长度 + 查询 + 排序不变就直接复用结果。
  List<MusicSong>? _visibleCache;
  List<MusicSong>? _visibleCacheSource;
  int _visibleCacheLength = -1;
  String _visibleCacheQuery = '';
  PlaylistSortMode _visibleCacheMode = PlaylistSortMode.defaultOrder;

  /// 进场：封面从 1.06 推近到 1.0、名字从下往上落位。一次性。
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 820),
  );

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    // 头图与标题是列表项里就有的已知信息：首帧先把主色采起来，别等曲目回来。
    // post-frame 先让首帧完成，再挂 340ms 让出进场动画；Timer 必须在 dispose
    // 里取消，否则 widget 测试会报 "Timer is still pending"。
    _tintGen++;
    final gen = _tintGen;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _tintGen) return;
      _tintTimer = Timer(const Duration(milliseconds: 340), () {
        if (!mounted || gen != _tintGen) return;
        unawaited(_loadTint(widget.playlist, gen));
      });
    });
    _load();
    _loadFavorite();
  }

  void _onScroll() {
    updatePlaylistScrollOffset(_scroll.offset, _scrollOffset);
  }

  // 后台补队列可以继续，歌单被盖住时只在重新可见后刷新一次列表。
  void _onPagesChanged() {
    if (!mounted) return;
    final mode = TickerMode.getValuesNotifier(context);
    if (!mode.value.enabled) {
      if (_waitingForVisibility == mode) return;
      _waitingForVisibility?.removeListener(_onPagesChanged);
      _waitingForVisibility = mode..addListener(_onPagesChanged);
      return;
    }
    _waitingForVisibility?.removeListener(_onPagesChanged);
    _waitingForVisibility = null;
    setState(() {});
  }

  @override
  void dispose() {
    _waitingForVisibility?.removeListener(_onPagesChanged);
    _pages?.onChanged = null;
    _searchTimer?.cancel();
    _tintGen++;
    _tintTimer?.cancel();
    _tintTimer = null;
    _tintNotifier.dispose();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _scrollOffset.dispose();
    _enter.dispose();
    super.dispose();
  }

  Future<void> _loadTint(MusicPlaylist pl, int gen) async {
    if (pl.cover.isEmpty) return;
    final c = await CoverSampler.dominantFromUrl(playlistArtworkUrl(pl.cover));
    if (!mounted || gen != _tintGen || c == null) return;
    // 不 setState：只有头部渐变的 ValueListenableBuilder 会重建。
    _tintNotifier.value = c;
  }

  /// 与 (songs 身份/长度, query, mode) 绑定的纯函数缓存。
  /// 收藏/播放状态变化等无关 setState 不再把 200 首重新过滤排序一遍。
  List<MusicSong> _visibleFor(List<MusicSong>? songs) {
    if (songs == null) return const <MusicSong>[];
    final cached = _visibleCache;
    if (cached != null &&
        identical(songs, _visibleCacheSource) &&
        songs.length == _visibleCacheLength &&
        _query == _visibleCacheQuery &&
        _sortMode == _visibleCacheMode) {
      return cached;
    }
    final result = visibleSongs(songs, _query, _sortMode);
    _visibleCache = result;
    _visibleCacheSource = songs;
    _visibleCacheLength = songs.length;
    _visibleCacheQuery = _query;
    _visibleCacheMode = _sortMode;
    return result;
  }

  LibraryEntry get _entry => playlistEntry(widget.playlist);

  Future<void> _loadFavorite() async {
    try {
      final on = await LibraryStore.contains(_entry);
      if (mounted) setState(() => _favorite = on);
    } catch (_) {
      // 读不出来就当没收藏。
    }
  }

  Future<void> _toggleFavorite() async {
    if (_accountBusy) return;
    HapticFeedback.selectionClick();
    final next = !_favorite;
    setState(() {
      _favorite = next;
      _accountBusy = true;
    });
    // 本机收藏夹 + 网易云账号一起写（以前是两枚胶囊）。
    var msg = next ? '已收藏这张歌单' : '已取消收藏';
    try {
      final saved = await LibraryStore.toggle(_entry);
      if (!mounted) return;
      if (saved != next) setState(() => _favorite = saved);
      final cb = widget.onAccountFavorite;
      final pl = widget.playlist;
      if (saved == next && cb != null && pl.source.id == 'wy' && pl.id > 0) {
        final r = await cb(pl.id, saved);
        if (r.contains('网易云账号')) {
          msg = next ? '$msg · 已同步网易云' : '已取消收藏 · 已同步网易云';
        } else if (r.contains('登录')) {
          msg = '$msg · 未登录网易云，只存本机';
        }
      }
    } catch (_) {
      if (mounted) setState(() => _favorite = !next);
      msg = '收藏失败，请稍后重试';
    } finally {
      if (mounted) setState(() => _accountBusy = false);
      showToast(msg);
    }
  }

  Future<void> _downloadAll() async {
    if (_downloadingAll || (_songs?.isEmpty ?? true)) return;
    final cb = widget.onDownloadAll;
    if (cb == null) return;
    if (widget.playlist.source == MusicPlatform.migu) {
      showToast('咪咕音源暂不支持下载');
      return;
    }
    final gen = _loadGen;
    setState(() => _downloadingAll = true);
    try {
      await _fillPages();
      if (!mounted || gen != _loadGen) return;
      if (_hasMore || _pageFailed) {
        showToast('曲目未能全部取完，请重试');
        return;
      }
      final songs = _songs!
          .where((song) => song.source != MusicPlatform.migu)
          .toList(growable: false);
      if (songs.isEmpty) {
        showToast('咪咕音源暂不支持下载');
        return;
      }
      cb(songs);
      showToast('已加入下载队列 · ${songs.length} 首');
    } finally {
      if (mounted) setState(() => _downloadingAll = false);
    }
  }

  void _queryChanged(String value) {
    _searchTimer?.cancel();
    setState(() => _query = value);
    if (value.trim().isEmpty || !_hasMore) return;
    _searchTimer = Timer(
      const Duration(milliseconds: 300),
      () => _fillPages(query: value),
    );
  }

  Future<void> _fillPages({String? query}) async {
    final gen = _loadGen;
    while (mounted && gen == _loadGen && _hasMore) {
      if (query != null && _query != query) return;
      if (!await _loadMore()) return;
    }
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    setState(() {
      _error = null;
    });
    try {
      final fetch = widget.fetcher ?? MusicFeed.songsOf;
      final songs = await fetch(widget.playlist);
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _pages?.onChanged = null;
        _pages = PlaylistPages(
          widget.playlist,
          songs,
          fetchPage: widget.pageFetcher,
        )..onChanged = _onPagesChanged;
        _error = songs.isEmpty ? '这个歌单没有取到曲目' : null;
      });
      // 封面与标题在骨架屏里已经可见：数据回来时保持稳定，避免「先透明
      // 再放大淡入」的跳闪（问题 #11）；只有首屏无封面时才播入场。
      if (widget.playlist.cover.isEmpty) {
        _enter.forward(from: 0);
      } else {
        _enter.value = 1;
      }
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _error = '取曲目失败，稍后再试';
      });
    }
  }

  Future<bool> _loadMore() => _pages!.loadMore();

  /// 档案行说「417 首」而列表只有一屏：剩下的数印在「加载更多」那行上。
  int get _leftCount {
    final total = widget.playlist.trackCount;
    final left = total - _offset;
    return left < 0 ? 0 : left;
  }

  String get _progress {
    final total = widget.playlist.trackCount;
    return total > 0 ? '$_offset/$total' : '$_offset 首';
  }

  bool get _showMoreRow {
    if (!_hasMore) return false;
    if (_pageFailed) return true;
    // 查找和下载会主动查到空页。普通浏览继续沿用未知总数时的满页判断。
    if (_query.trim().isNotEmpty) return false;
    return _moreBusy || widget.playlist.trackCount > 0 || _offset >= 20;
  }

  Future<void> _play(MusicSong song, {bool shuffle = false}) async {
    if (_busy) return;
    final pages = _pages;
    if (pages == null || pages.songs.isEmpty) return;
    final songs = shuffle ? ([...pages.songs]..shuffle()) : pages.songs;
    final start = shuffle ? 0 : songs.indexOf(song);
    if (start < 0) return;
    if (songs[start].source == MusicPlatform.migu) {
      showToast('咪咕没有试听地址');
      return;
    }
    setState(() => _busy = true);
    try {
      // 当前歌曲也包含在首批里，入库一次即可。后续页只追加，不动播放指针。
      final books = [for (final s in songs) musicBook(s)];
      widget.state.adoptMany(books);
      widget.state.queue.setList(
        [for (final b in books) QueueItem(b.id, 1)],
        startAt: start,
        shuffle: shuffle,
      );
      if (widget.fetcher == null || widget.pageFetcher != null) {
        unawaited(pages.appendToQueue(widget.state));
      }
      await widget.onOpenBook(books[start].id);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _playAll({bool shuffle = false}) async {
    final songs = _songs;
    if (songs == null || songs.isEmpty) return;
    await _play(songs.first, shuffle: shuffle);
  }

  @override
  Widget build(BuildContext context) {
    final songs = _songs;
    final shown = _visibleFor(songs);
    final size = MediaQuery.sizeOf(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final cardSide = PlaylistDetailCover.sideFor(size.width);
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
        child: RepaintBoundary(
          // 取色只驱动这一小块渐变：ValueListenableBuilder 重建时下面 200+ 行
          // 作为 child 原样复用，TweenAnimationBuilder 的时长/曲线契约不变。
          child: ValueListenableBuilder<Color?>(
            valueListenable: _tintNotifier,
            builder: (context, tint, child) => PlaylistSurface(
              tint: tint ?? _tint,
              scrollOffset: _scrollOffset,
              topBar: _topBar(topInset, cardSide),
              child: child!,
            ),
            child: songs == null
                ? _error != null
                      ? Padding(
                          padding: EdgeInsets.only(top: topInset),
                          child: _placeholder(true, _error),
                        )
                      : DetailLoadingSkeleton(
                          isPlaylist: true,
                          coverUrl: playlistArtworkUrl(widget.playlist.cover),
                          title: widget.playlist.name,
                          subtitle: widget.playlist.trackCount > 0
                              ? '${widget.playlist.source.label} · ${widget.playlist.trackCount} 首'
                              : widget.playlist.source.label,
                          coverSize: cardSide,
                          topInset: topInset,
                          headerTitleSize: 26,
                          headerTitleLineHeight: 32,
                          headerHorizontal: 28,
                        )
                : RepaintBoundary(
                    child: CustomScrollView(
                      controller: _scroll,
                      physics: const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics(),
                      ),
                      // 预缓存视口外 640dp，惯性滚动更平滑。
                      scrollCacheExtent: const ScrollCacheExtent.pixels(640),
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.only(
                            top: topInset + PlaylistDetailCover.top,
                          ),
                          sliver: SliverList.list(
                            children: [
                              _cover(widget.playlist, cardSide),
                              const SizedBox(height: 22),
                              _identity(widget.playlist),
                              const SizedBox(height: 20),
                              _actions(),
                              const SizedBox(height: 22),
                              IosSectionHeader(
                                _downloadingAll
                                    ? '正在获取曲目 $_progress'
                                    : '曲目 ${songs.length}',
                              ),
                              if (songs.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: MeiloSkin.pagePad,
                                  ),
                                  child: IosFooterText(_error ?? '这个歌单没有取到曲目'),
                                ),
                              if (songs.isNotEmpty) ...[
                                PlaylistFilterBar(
                                  searchKey: const ValueKey(
                                    'playlist-search-input',
                                  ),
                                  sortKey: const ValueKey('playlist-sort-btn'),
                                  query: _query,
                                  mode: _sortMode,
                                  onQueryChanged: _queryChanged,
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
                                        IosFooterText(
                                          _pageFailed
                                              ? '已加载的曲目中没有匹配的歌曲'
                                              : _hasMore
                                              ? '正在查找更多曲目…'
                                              : '歌单内没有匹配的歌曲',
                                        ),
                                        const SizedBox(height: 8),
                                        Pressable(
                                          onTap: () {
                                            _searchTimer?.cancel();
                                            setState(() {
                                              _query = '';
                                              _sortMode =
                                                  PlaylistSortMode.defaultOrder;
                                            });
                                          },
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
                            ],
                          ),
                        ),
                        if (shown.isNotEmpty) ...[
                          // 曲目仍坐在透明色面上，只创建视口附近的行。
                          IosGroupedSliver(
                            dark: true,
                            color: Colors.transparent,
                            dividerColor: Colors.white.withValues(alpha: 0.10),
                            itemCount: shown.length,
                            itemBuilder: (context, index) =>
                                _row(shown[index], index),
                          ),
                        ],
                        if (_showMoreRow)
                          SliverToBoxAdapter(child: _moreRow()),
                        // 底栏高度运行时实测：订阅后换曲 / 迷你条出现时
                        // 留白立刻跟上。
                        ListenableBuilder(
                          listenable: widget.state.structuralChanges,
                          builder: (context, _) => SliverToBoxAdapter(
                            key: const ValueKey<String>(
                              'playlist-bottom-spacer',
                            ),
                            child: SizedBox(
                              // 常驻底栏（问题 #7）：最后一行停在迷你条 + Dock 上方。
                              height:
                                  calculateBottomInset(
                                    context,
                                    hasActiveTrack: widget.state.hasActiveTrack,
                                    measured: widget.state.bottomClusterHeight,
                                  ) +
                                  24,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  /// 按钮常驻，正文歌单名滚入模糊区后再显示居中小标题。
  Widget _topBar(double topInset, double side) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: DetailScrollTopBar(
        scrollOffset: _scrollOffset,
        topInset: topInset,
        title: widget.playlist.name,
        titleKey: const ValueKey('playlist-topbar-title'),
        backdropKey: const ValueKey('playlist-topbar-backdrop'),
        collapseStart: side + PlaylistDetailCover.titleStart,
        collapseEnd: side + PlaylistDetailCover.titleEnd,
        leading: _glassCircle(
          key: const ValueKey('playlist-back'),
          label: '返回',
          icon: AppIcons.playlistBack,
          onTap: widget.onClose,
        ),
        trailing: <Widget>[
          _glassCircle(
            key: const ValueKey('playlist-favorite'),
            label: _favorite ? '已收藏' : '收藏歌单',
            icon: _favorite ? AppIcons.heartFilled : AppIcons.heartOutline,
            iconColor: _favorite ? const Color(0xFFFF6B81) : Colors.white,
            onTap: _toggleFavorite,
          ),
          if (widget.onDownloadAll != null &&
              widget.playlist.source != MusicPlatform.migu) ...[
            const SizedBox(width: 8),
            _glassCircle(
              key: const ValueKey('playlist-download'),
              label: _downloadingAll
                  ? '正在获取曲目 $_progress'
                  : '下载全部',
              icon: AppIcons.download,
              loading: _downloadingAll,
              onTap: (_songs?.isNotEmpty ?? false) && !_downloadingAll
                  ? _downloadAll
                  : null,
            ),
          ],
        ],
      ),
    );
  }

  /// 玻璃圆：42dp 一颗，统一走 [IosGlassPillButton]（真折射 / 高对比度兜底）。
  Widget _glassCircle({
    Key? key,
    required String label,
    required IconData icon,
    required VoidCallback? onTap,
    Color iconColor = Colors.white,
    bool loading = false,
  }) {
    final live = onTap != null;
    return IosGlassPillButton(
      key: key,
      width: 42,
      height: 42,
      dark: true,
      quality: GlassQuality.premium,
      semanticLabel: label,
      onTap: onTap,
      child: loading
          ? const CupertinoActivityIndicator(radius: 9, color: Colors.white)
          : Icon(
              icon,
              size: 20,
              color: live ? iconColor : Colors.white.withValues(alpha: 0.45),
            ),
    );
  }

  Widget _cover(MusicPlaylist pl, double side) {
    return DetailScrollBuilder(
      offset: _scrollOffset,
      select: detailCoverOverscrollScale,
      builder: (context, scale, child) {
        final reduced = Motion.reduced(context);
        return Transform.scale(
          key: const ValueKey('playlist-cover-overscroll'),
          scale: reduced ? 1.0 : scale,
          alignment: Alignment.bottomCenter,
          child: child,
        );
      },
      child: Center(
        child: AnimatedBuilder(
          animation: _enter,
          builder: (context, child) {
            final enterReduced = Motion.reduced(context);
            final t = enterReduced
                ? 1.0
                : Motion.enter.transform(_enter.value.clamp(0.0, 1.0));
            return Opacity(
              opacity: t.clamp(0.0, 1.0),
              child: Transform.scale(scale: 1.06 - 0.06 * t, child: child),
            );
          },
          child: PlaylistDetailCover(
            covers: [playlistArtworkUrl(pl.cover)],
            size: side,
          ),
        ),
      ),
    );
  }

  /// 名字块：歌单名（26dp 白）→ 简介 → 曲目数 / 来源 → 音质牌。
  Widget _identity(MusicPlaylist pl) {
    final tracking = iosTracking(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        children: [
          AnimatedBuilder(
            animation: _enter,
            builder: (context, child) {
              final reduced = Motion.reduced(context);
              final t = reduced
                  ? 1.0
                  : Motion.enter.transform(_enter.value.clamp(0.0, 1.0));
              return Opacity(
                opacity: t.clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(0, (1 - t) * 14),
                  child: child,
                ),
              );
            },
            child: Text(
              pl.name,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: MeiloType.style(
                size: 26,
                lineHeight: 32,
                weight: FontWeight.w700,
                color: Colors.white,
                tracking: tracking,
              ),
            ),
          ),
          if (pl.desc.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, box) {
                final style = MeiloType.footnote(tracking)
                    .copyWith(color: Colors.white.withValues(alpha: 0.78));
                // 只有真的被两行截断才给 MORE，短介绍不摆一颗点不动的按钮。
                final painter = TextPainter(
                  text: TextSpan(text: pl.desc, style: style),
                  maxLines: 2,
                  textDirection: TextDirection.ltr,
                  // 大字号下同样是两行，裸 TextPainter 会漏判截断、
                  // 让 MORE 按钮消失；测量必须跟 Text 用同一档缩放。
                  textScaler: MediaQuery.textScalerOf(context),
                )..layout(maxWidth: box.maxWidth);
                final overflows = painter.didExceedMaxLines;
                return Column(
                  children: [
                    AnimatedSize(
                      duration: Motion.of(
                        context,
                        const Duration(milliseconds: 220),
                      ),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: Text(
                        pl.desc,
                        textAlign: TextAlign.center,
                        maxLines: _expanded || !overflows ? null : 2,
                        overflow: TextOverflow.ellipsis,
                        style: style,
                      ),
                    ),
                    if (overflows) ...[
                      const SizedBox(height: 4),
                      Pressable(
                        key: const ValueKey('playlist-more'),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _expanded = !_expanded);
                        },
                        builder: (context, pressed) => Text(
                          _expanded ? '收起' : 'MORE',
                          style: MeiloType.footnote(tracking).copyWith(
                            color: Colors.white.withValues(
                              alpha: pressed ? 1.0 : 0.62,
                            ),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
          if (pl.subtitle.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              pl.subtitle,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeiloType.footnote(tracking)
                  .copyWith(color: Colors.white.withValues(alpha: 0.60)),
            ),
          ],
          if (pl.quality.isNotEmpty) ...[
            const SizedBox(height: 8),
            _qualityBadge(pl.quality),
          ],
        ],
      ),
    );
  }

  /// Apple Music 双等宽胶囊：播放 / 随机播放。收藏与下载已移入顶栏玻璃圆钮。
  Widget _actions() {
    final enabled = _songs != null && _songs!.isNotEmpty;
    return DetailPlayShuffleBar(
      playKey: const ValueKey('playlist-play'),
      shuffleKey: const ValueKey('playlist-shuffle'),
      onPlay: enabled ? _playAll : null,
      onShuffle: enabled ? () => _playAll(shuffle: true) : null,
    );
  }

  /// 音质牌：白描边 + 白字（与专辑页同一套）。
  Widget _qualityBadge(String quality) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.white.withValues(alpha: 0.34)),
      ),
      child: Text(
        quality,
        style: MeiloType.style(
          size: 10,
          weight: FontWeight.w600,
          color: Colors.white.withValues(alpha: 0.88),
          tracking: 0.2,
        ),
      ),
    );
  }

  Widget _row(MusicSong song, int index) {
    // 行只读「当前曲目 / 播放状态 / 收藏」等结构字段，不读 position：
    // 直接听 AppState 会随每秒 5 次的进度 notify 重建整张列表。
    return ListenableBuilder(
      listenable: widget.state.structuralChanges,
      builder: (context, _) => _rowContent(song, index),
    );
  }

  Widget _rowContent(MusicSong song, int index) {
    final tracking = iosTracking(context);
    final book = musicBook(song);
    final active = isActiveMusicTrack(widget.state, song: song);
    // 取色底深，正在播放行标题统一白色 + 粗体；不依赖 accent（浅色模式下
    // accent 可能是纯黑，画在深色卡片上无法区分）。
    const activeColor = Colors.white;
    return Builder(
      builder: (rowContext) => AppleSwipeTrackRow(
        key: ValueKey<String>('apple-swipe-row-playlist-${song.id}'),
        onPlayNext: () => _queueSong(song, next: true),
        onPlayLast: () => _queueSong(song, next: false),
        isFavorite: widget.state.isFaved(book.id),
        onToggleFavorite: () => _toggleSongFavorite(song, book),
        child: IosListRow(
          key: ValueKey<String>('playlist-song-row-${song.id}'),
          // 行首改成封面缩略图（原来是序号）：歌单里的歌没有封面看着像没加载完。
          // 当前播放曲只在封面上叠一层暗罩与动态波形，其余行保持原样。
          leading: SizedBox(
            width: 44,
            height: 44,
            child: PlayingCoverOverlay(
              isActive: active,
              playing: widget.state.playing,
              borderRadius: MeiloSkin.radiusRowCover,
              child: CoverArt(
                url: song.cover,
                size: 44,
                // 44dp 的小图按 44px 解码：不继承播放页大封面的 decodeSize。
                decodeSize: 44,
                radius: MeiloSkin.radiusRowCover,
              ),
            ),
          ),
          title: song.name,
          titleColor: active ? activeColor : null,
          titleWeight: active ? FontWeight.w700 : null,
          subtitle: song.subtitleCompact.isEmpty ? null : song.subtitleCompact,
          subtitleMaxLines: 1,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (song.quality.isNotEmpty) ...[
                _qualityBadge(song.quality),
                const SizedBox(width: 6),
              ],
              Text(
                song.lengthLabel,
                style: MeiloType.withTabular(
                  MeiloType.caption1(tracking)
                      .copyWith(color: Colors.white.withValues(alpha: 0.55)),
                ),
              ),
              const SizedBox(width: 6),
              Builder(builder: (ctx) => _songMenuButton(ctx, song)),
            ],
          ),
          onTap: () => _play(song),
          onLongPress: () => _showSongContextMenu(rowContext, song),
        ),
      ),
    );
  }

  void _toggleSongFavorite(MusicSong song, BookAudio book) {
    widget.state.adoptMany(<BookAudio>[book]);
    widget.state.toggleFavOf(book.id);
    final fav = widget.state.isFaved(book.id);
    showToast(fav ? '已收藏 · ${song.name}' : '已取消收藏 · ${song.name}');
  }

  /// 行尾 ⋯（与专辑页同一组动作）。
  Widget _songMenuButton(BuildContext anchor, MusicSong song) {
    return Pressable(
      key: ValueKey('playlist-song-menu-${song.id}'),
      onTap: () => _showSongContextMenu(anchor, song),
      builder: (context, pressed) => Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Icon(
          AppIcons.more,
          size: 20,
          color: Colors.white.withValues(alpha: pressed ? 1.0 : 0.55),
        ),
      ),
    );
  }

  /// ⋯ 菜单与长按 Context Menu 共用同一组动作，业务逻辑只写一份。
  Future<void> _runSongAction(String value, MusicSong song) async {
    switch (value) {
      case 'next':
        _queueSong(song, next: true);
      case 'queue':
        _queueSong(song, next: false);
      case 'playlist':
        if (!mounted) return;
        await showAddToPlaylistSheet(context: context, song: song);
      case 'download':
        if (song.source == MusicPlatform.migu) {
          showToast('咪咕音源暂不支持下载');
          return;
        }
        widget.onDownloadAll?.call([song]);
        showToast('已加入下载队列 · 1 首');
    }
  }

  /// 单曲分享：打开海报抽屉，参数全部取自这一行曲目。
  Future<void> _shareSong(MusicSong song) {
    return showSongShareSheet(
      context: context,
      title: song.name,
      artist: song.artist,
      coverUrl: song.cover,
      rid: song.rid.isNotEmpty ? song.rid : song.playRid,
      qualityLabel: song.quality,
      platformLabel: song.source.label,
      palette: null,
      dark: true,
    );
  }

  /// 曲目行长按：Apple 风格的悬浮预览 + 毛玻璃菜单，动作与行尾 ⋯ 同源。
  Future<void> _showSongContextMenu(BuildContext anchor, MusicSong song) async {
    final RenderBox? box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final Offset topLeft = box.localToGlobal(Offset.zero);
    final Rect anchorRect = topLeft & box.size;

    final actions = <IosContextAction>[
      IosContextAction(
        label: '下一首播放',
        icon: AppIcons.play,
        onTap: () => _runSongAction('next', song),
      ),
      IosContextAction(
        label: '加入播放队列',
        icon: AppIcons.queue,
        onTap: () => _runSongAction('queue', song),
      ),
      IosContextAction(
        label: '添加到歌单',
        icon: AppIcons.playlistAdd,
        onTap: () => _runSongAction('playlist', song),
      ),
      IosContextAction(
        label: widget.state.isFaved(musicBook(song).id) ? '取消收藏' : '收藏',
        icon: widget.state.isFaved(musicBook(song).id)
            ? AppIcons.heartFilled
            : AppIcons.heartOutline,
        onTap: () => _toggleSongFavorite(song, musicBook(song)),
      ),
      IosContextAction(
        label: '分享歌曲',
        icon: AppIcons.share,
        onTap: () => unawaited(_shareSong(song)),
      ),
    ];
    if (widget.onDownloadAll != null && song.source != MusicPlatform.migu) {
      actions.add(
        IosContextAction(
          label: '下载这首歌',
          icon: AppIcons.download,
          onTap: () => _runSongAction('download', song),
        ),
      );
    }

    await showIosContextMenu(
      context: context,
      dark: true,
      anchorRect: anchorRect,
      surfaceTint: _tint,
      preview: IosContextPreviewCard(
        dark: true,
        coverUrl: song.cover,
        title: song.name,
        subtitle: song.subtitleCompact.isEmpty ? null : song.subtitleCompact,
        surfaceTint: _tint,
      ),
      actions: actions,
    );
  }

  void _queueSong(MusicSong song, {required bool next}) {
    final book = musicBook(song);
    widget.state.adoptMany([book]);
    final item = QueueItem(book.id, 1);
    if (next) {
      widget.state.queue.insertNext(item);
      showToast('下一首播放 · ${song.name}');
    } else {
      widget.state.queue.append(item);
      showToast('已加入播放队列 · ${song.name}');
    }
  }

  Widget _placeholder(bool dark, String? error) {
    if (error == null) {
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CupertinoActivityIndicator(
            color: Colors.white.withValues(alpha: 0.7),
          ),
        ),
      );
    }
    return Center(
      child: IosEmpty(
        icon: AppIcons.cloudOff,
        title: error,
        action: Pressable(
          onTap: _load,
          builder: (context, pressed) => AnimatedScale(
            scale: pressed ? 0.96 : 1,
            duration: Motion.fast,
            curve: Curves.easeOut,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
              ),
              child: Text(
                '重试',
                style: MeiloType.style(
                  size: MeiloSkin.cardTitle,
                  weight: FontWeight.w600,
                  color: Colors.white,
                  tracking: iosTracking(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 「加载更多」那一行：右边写还剩多少首，取的时候换成转圈。
  Widget _moreRow() {
    final tracking = iosTracking(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: IosGroupedCard(
        dark: true,
        color: Colors.transparent,
        dividerColor: Colors.white.withValues(alpha: 0.10),
        children: [
          IosListRow(
            title: _moreBusy
                ? '正在取…'
                : (_pageFailed ? '加载失败，点击重试' : '加载更多'),
            titleColor: Colors.white,
            trailing: _moreBusy
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CupertinoActivityIndicator(
                      radius: 8,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  )
                : widget.playlist.trackCount > 0
                ? Text(
                    '还剩 $_leftCount 首',
                    style: MeiloType.caption1(tracking)
                        .copyWith(color: Colors.white.withValues(alpha: 0.55)),
                  )
                : null,
            onTap: _moreBusy
                ? null
                : _query.trim().isEmpty
                ? _loadMore
                : () => _fillPages(query: _query),
          ),
        ],
      ),
    );
  }
}
