import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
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

/// 序号列宽 28dp：与行内序号单行数字的自然宽度取齐，也让整列数字右缘对齐。

/// 歌单 / 榜单详情。
///
/// 音乐模式的两类卡片（推荐歌单、榜单）点进来都是这一页 —— 榜单本来就是网易云
/// 自己的歌单，详情接口同一条（`/api/playlist/detail?id=`，实测一次给 200 首）。
///
/// 版式照 MeiloX 歌单详情（iOS 17 Apple Music 的 playlist detail）：顶栏 62dp
/// 只有一枚返回箭头，下面左图右文（封面 148 / 圆角 radiusCover），紧接一枚强调色
/// 的「播放全部」胶囊，再往下是 `IosListRow` 的行（序号 / 标题+歌手 / 时长）。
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
  List<MusicSong>? _songs;
  String? _error;
  bool _busy = false;
  bool _favorite = false;
  bool _accountBusy = false;
  bool _moreBusy = false;
  bool _moreDone = false;
  bool _expanded = false;
  int _loadGen = 0;

  /// 滚动折叠与封面过拽的单一数据源：控制器写、顶栏与封面读。
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0.0);

  /// 歌单内查找与排序（只看视图，不改 [MusicPlaylist] 的原始曲目顺序）。
  String _query = '';
  PlaylistSortMode _sortMode = PlaylistSortMode.defaultOrder;

  /// 上一批回来多少首：源站没给总首数时（[MusicPlaylist.trackCount] 为 0），
  /// 靠它判断「这一页是满的，可能还有下一页」。
  int _lastBatch = 0;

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

  TintFace get _face => TintFace(_tint);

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
    // 顶栏只需 -120..340 这段偏移；越过完全折叠范围后钳位，滚过大量曲目时
    // 不再每像素通知顶栏重建。非边界处变化 < 0.5dp 不写，滤掉亚像素抖动。
    final raw = _scroll.offset;
    final v = raw.clamp(-120.0, 340.0);
    final next = v == raw || v == -120.0 || v == 340.0
        ? v
        : ((v - _scrollOffset.value).abs() < 0.5 ? _scrollOffset.value : v);
    if (next != _scrollOffset.value) _scrollOffset.value = next;
  }

  @override
  void dispose() {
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

  LibraryEntry get _entry {
    final pl = widget.playlist;
    return LibraryEntry(
      kind: LibraryKind.playlist,
      sourceId: pl.source.id,
      id: pl.mid.isNotEmpty ? pl.mid : '${pl.id}',
      name: pl.name,
      cover: pl.cover,
      artist: pl.desc,
      trackCount: pl.trackCount,
      quality: pl.quality,
    );
  }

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

  void _downloadAll() {
    final songs = _songs;
    if (songs == null || songs.isEmpty) return;
    final cb = widget.onDownloadAll;
    if (cb == null) return;
    cb(songs);
    showToast('已加入下载队列 · ${songs.length} 首');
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
        _songs = songs;
        _lastBatch = songs.length;
        _moreDone = false;
        _moreBusy = false;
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

  /// 「加载更多」：再要一页曲目接到尾巴上。
  ///
  /// 网易云一次给 200 首、酷狗歌单一次只给 40 首却常有几百首，所以这页必须
  /// 能翻。回来空表就把那行键收起来，不留一颗按了没反应的键。
  Future<void> _loadMore() async {
    final songs = _songs;
    if (songs == null || _moreBusy || _moreDone) return;
    final gen = _loadGen;
    setState(() => _moreBusy = true);
    try {
      final fetch =
          widget.pageFetcher ??
          (MusicPlaylist pl, int offset) =>
              MusicFeed.songsPage(pl, offset: offset);
      final next = await fetch(widget.playlist, songs.length);
      if (!mounted || gen != _loadGen) return;
      setState(() {
        if (next.isEmpty) {
          _moreDone = true;
        } else {
          final seen = <String>{for (final s in songs) s.playRid};
          _songs = <MusicSong>[
            ...songs,
            ...next.where((s) => seen.add(s.playRid)),
          ];
        }
        _lastBatch = next.length;
      });
    } catch (_) {
      // 取不回来就留着那行键，用户还能再点一次。
    } finally {
      if (mounted && gen == _loadGen) setState(() => _moreBusy = false);
    }
  }

  /// 档案行说「417 首」而列表只有一屏：剩下的数印在「加载更多」那行上。
  int get _leftCount {
    final total = widget.playlist.trackCount;
    final left = total - (_songs?.length ?? 0);
    return left < 0 ? 0 : left;
  }

  bool get _hasMore {
    if (_moreDone) return false;
    final songs = _songs;
    if (songs == null || songs.isEmpty) return false;
    final total = widget.playlist.trackCount;
    if (total > 0) return songs.length < total;
    return _lastBatch >= 20;
  }

  Future<void> _play(MusicSong song, {bool shuffle = false}) async {
    if (_busy) return;
    // 先把真正要起播的那首定下来再拦截：随机播放时用户点的是任意一行，
    // 之前只检查被点的 song，洗牌后起播曲可能是咪咕（无试听地址），
    // 状态却已经写完、甚至已经开始 onOpenBook，造成时序错位。
    final chosen = shuffle
        ? ([...(_songs ?? const <MusicSong>[])]..shuffle(math.Random()))
        : _songs;
    if (shuffle && (chosen == null || chosen.isEmpty)) return;
    final currentSong = shuffle ? chosen!.first : song;
    if (currentSong.source == MusicPlatform.migu) {
      showToast('咪咕没有试听地址');
      return;
    }
    setState(() => _busy = true);
    try {
      // 随机播放：整张歌单一起入队，但队列顺序被打乱，指针落在 0。
      final songs = chosen;
      final current = currentSong;
      final book = musicBook(current);
      widget.state.adoptRemote(book);
      // 点歌单里的某一首 = 从这一首开始顺序听完这张歌单。音乐模式的待播清单
      // 就是靠这一步填满的：不排列表的话，放完一首就只能停在那里（听书模式
      // 的「下一回」对单集专辑无意义）。整张列表一起入队，指针落在被点的那首。
      if (songs != null && songs.length > 1) {
        // 整张歌单一起收编进内存库 —— 不这么做的话，队列里除当前这首以外
        // 全是「未知曲目」：待播清单要画封面和曲名，查的是 db，不是这份列表。
        final books = [for (final s in songs) musicBook(s)];
        widget.state.adoptMany(books);
        widget.state.queue.setList(
          [for (final b in books) QueueItem(b.id, 1)],
          startAt: shuffle ? 0 : songs.indexOf(song),
          shuffle: shuffle,
        );
      } else {
        widget.state.queue.setSingle(book.id, 1);
      }
      await widget.onOpenBook(book.id);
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
    // 歌单封面比专辑封面矮一档：名字可能两三行，得给下面留位置。
    final cardSide = math.min(size.width * 0.62, 260.0);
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
            builder: (context, tint, child) => TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: tint ?? _tint),
              duration: Motion.of(context, const Duration(milliseconds: 420)),
              curve: Curves.easeOutCubic,
              builder: (context, animatedTint, inner) => DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: TintFace(animatedTint ?? _tint).page,
                    stops: const [0.0, 0.55, 1.0],
                  ),
                ),
                child: inner,
              ),
              child: child,
            ),
            child: Stack(
            children: [
              Positioned.fill(
                child: songs == null
                    ? _error != null
                          ? Padding(
                              padding: EdgeInsets.only(top: topInset),
                              child: _placeholder(true, _error),
                            )
                          : DetailLoadingSkeleton(
                              coverUrl: playlistArtworkUrl(
                                widget.playlist.cover,
                              ),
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
                            padding: EdgeInsets.only(top: topInset + 14),
                            sliver: SliverList.list(
                              children: [
                                _cover(widget.playlist, cardSide),
                                const SizedBox(height: 22),
                                _identity(widget.playlist),
                                const SizedBox(height: 20),
                                _actions(),
                                const SizedBox(height: 22),
                                IosSectionHeader('曲目 ${songs.length}'),
                                if (songs.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: MeiloSkin.pagePad,
                                    ),
                                    child: IosFooterText(
                                      _error ?? '这个歌单没有取到曲目',
                                    ),
                                  ),
                                if (songs.isNotEmpty) ...[
                                  PlaylistFilterBar(
                                    searchKey: const ValueKey(
                                      'playlist-search-input',
                                    ),
                                    sortKey: const ValueKey(
                                      'playlist-sort-btn',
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
                              ],
                            ),
                          ),
                          if (shown.isNotEmpty) ...[
                            // 曲目仍坐在透明色面上，只创建视口附近的行。
                            IosGroupedSliver(
                              dark: true,
                              color: Colors.transparent,
                              dividerColor: Colors.white.withValues(
                                alpha: 0.10,
                              ),
                              itemCount: shown.length,
                              itemBuilder: (context, index) =>
                                  _row(shown[index], index),
                            ),
                            if (_hasMore) SliverToBoxAdapter(child: _moreRow()),
                          ],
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
              _topBar(topInset),
            ],
          ),
        ),
      ),
      ),
    );
  }

  /// 平时只一颗玻璃返回圆；滚过封面后底衬渐显、居中歌单名落位。静止态
  /// 不挂载标题文本，正文里的歌单名仍是唯一一份。
  Widget _topBar(double topInset) {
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
        tintFace: _face,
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
          if (widget.onDownloadAll != null) ...[
            const SizedBox(width: 8),
            _glassCircle(
              key: const ValueKey('playlist-download'),
              label: '下载全部',
              icon: AppIcons.download,
              onTap: (_songs?.isNotEmpty ?? false) ? _downloadAll : null,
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
      child: Icon(
        icon,
        size: 20,
        color: live ? iconColor : Colors.white.withValues(alpha: 0.45),
      ),
    );
  }

  Widget _cover(MusicPlaylist pl, double side) {
    return ValueListenableBuilder<double>(
      valueListenable: _scrollOffset,
      builder: (context, offset, _) {
        final reduced = Motion.reduced(context);
        return Transform.scale(
          key: const ValueKey('playlist-cover-overscroll'),
          scale: reduced ? 1.0 : detailCoverOverscrollScale(offset),
          alignment: Alignment.bottomCenter,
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
              // 把封面 + blurRadius:34 阴影栅格化进独立 layer：滚动/入场动画
              // 只做 GPU 缩放这张缓存纹理，不再每帧重画昂贵的大半径阴影。
              child: RepaintBoundary(
                child: Container(
                  decoration: const BoxDecoration(
                    boxShadow: [
                      BoxShadow(
                        color: Color(0x59000000),
                        blurRadius: 34,
                        offset: Offset(0, 16),
                      ),
                    ],
                  ),
                  child: CoverArt(
                    url: playlistArtworkUrl(pl.cover),
                    size: side,
                    radius: 14,
                  ),
                ),
              ),
            ),
          ),
        );
      },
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
    if (widget.onDownloadAll != null) {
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
            title: _moreBusy ? '正在取…' : '加载更多',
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
            onTap: _moreBusy ? null : _loadMore,
          ),
        ],
      ),
    );
  }
}
