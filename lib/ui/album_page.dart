import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../album_detail.dart';
import 'add_to_playlist_sheet.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../core/skin_controller.dart';
import '../library_store.dart';
import '../models.dart';
import '../palette.dart';
import '../music_book.dart';
import '../music_feed.dart';
import '../music_platform.dart';
import '../music_search_rows.dart';
import '../queue.dart';
import '../state.dart';
import 'common.dart';
import 'detail_loading_skeleton.dart';
import 'detail_scroll_header.dart';
import 'ios/app_icons.dart';
import 'ios/context_menu.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';
import 'ios/swipe_track_row.dart';
import 'tint_face.dart';
import 'toast.dart';
import 'song_share_sheet.dart';

/// 把专辑封面换成大图尺寸。
@visibleForTesting
String albumArtworkUrl(String url) {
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

/// 专辑底注的时长口径：整张专辑的秒数 → Apple Music 那句「N 分钟 / H 小时 M 分钟」。
///
/// 不足一分钟写「45 秒」，整分钟往上写「46 分钟」，超过一小时写「1 小时 12 分钟」。
/// 没有时长数据（全为 0）时返回空串，调用处据此只写「N 首歌曲」。
@visibleForTesting
String formatAlbumDuration(int totalSeconds) {
  if (totalSeconds <= 0) return '';
  if (totalSeconds < 60) return '$totalSeconds 秒';
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  if (hours > 0) {
    final rest = (totalSeconds % 3600) ~/ 60;
    return rest > 0 ? '$hours 小时 $rest 分钟' : '$hours 小时';
  }
  return '$minutes 分钟';
}

/// 专辑详情页（照 Sollin 那张专辑页的形态）。
///
/// 大封面（自带投影）+ 名字 + 「艺人 · 平台 · 发行日期 · N 首」+ 可展开的简介；
/// 下面两枚胶囊（收藏到音乐库 / 刷新）与两枚宽键（播放 / 随机播放）；
/// 最后是「歌曲 N」列表。取数在 [AlbumDetailService]。
class AlbumPage extends StatefulWidget {
  const AlbumPage({
    super.key,
    required this.playlist,
    required this.state,
    required this.onOpenBook,
    required this.onClose,
    this.service,
    this.onDownloadAll,
    this.onAccountFavorite,
    this.onOpenArtist,
  });

  final MusicPlaylist playlist;
  final AppState state;
  final Future<void> Function(String bookId) onOpenBook;
  final VoidCallback onClose;

  /// 整张下载：主壳收下曲目后逐个丢进 DownloadManager。
  final void Function(List<MusicSong> songs)? onDownloadAll;

  /// 收藏到网易云账号（返回一句能直接摆进 toast 的结果）。第二参是
  /// 「收」还是「取消」—— 一键收藏要两个方向都同步得回去。
  final Future<String> Function(int albumId, bool subscribe)? onAccountFavorite;

  /// 只给测试注入：默认打真实接口。
  final AlbumDetailService? service;

  /// 点头像下的艺人名字进歌手页（Apple Music 专辑头部的艺人链接）。
  final void Function(MusicSearchRow artist)? onOpenArtist;

  @override
  State<AlbumPage> createState() => _AlbumPageState();
}

class _AlbumPageState extends State<AlbumPage> with TickerProviderStateMixin {
  /// 封面进场 + 横移的合并流，initState 里构造一次，动画期间只订阅一次。
  late final Listenable _heroMotion;

  late final AlbumDetailService _service =
      widget.service ?? AlbumDetailService();

  AlbumDetail? _detail;
  String? _error;
  bool _busy = false;
  bool _loading = false;
  int _loadGen = 0;
  bool _favorite = false;
  bool _expanded = false;
  bool _accountBusy = false;

  /// 滚动折叠与封面过拽的单一数据源。ScrollController 负责驱动，
  /// ValueNotifier 只把「偏移量」这一个数递给顶栏和封面，避免整页 setState。
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0.0);

  /// 整页底色：从专辑封面抽一颗主色，归一化后铺满整页（Apple Music iOS 27
  /// 的做法：图和列表都坐在这片色面上，不再有「白页面 + 深色封面」的断层）。
  /// 抽不到色时用中性深灰蓝兜底，白字照样读得清。
  Color _tint = TintFace.fallback;

  TintFace get _face => TintFace(_tint);

  /// 进场：封面从 1.06 推近到 1.0、名字从下往上落位。一次性。
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 820),
  );

  /// 封面停住后的极慢「活着」：40 秒横移一来回、18 秒明度呼吸一来回。
  /// 周期故意和歌手页不同，两个页面同屏（转场时）也不会同频闪。
  late final AnimationController _pan = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 40),
  );
  late final AnimationController _breathe = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );

  @override
  void initState() {
    super.initState();
    _heroMotion = Listenable.merge(<Listenable>[_enter, _pan]);
    _scroll.addListener(_onScroll);
    _load();
    // 列表项自带封面，首帧就开始取主色；详情接口可能慢几分钟（_load 已递增 _loadGen）。
    if (widget.playlist.cover.isNotEmpty) {
      unawaited(_loadTintUrl(widget.playlist.cover, _loadGen));
    }
    _loadFavorite();
  }

  void _onScroll() {
    // 顶栏只需 -120..340 这段偏移；越过完全折叠范围后钳位，避免滚过 200 首
    // 曲目时每像素都通知顶栏重建。非边界处变化 < 0.5dp 也不写，滤掉亚像素抖动。
    final raw = _scroll.offset;
    final v = raw.clamp(-120.0, 340.0);
    final next = v == raw || v == -120.0 || v == 340.0
        ? v
        : ((v - _scrollOffset.value).abs() < 0.5 ? _scrollOffset.value : v);
    if (next != _scrollOffset.value) _scrollOffset.value = next;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncArtMotion();
  }

  /// 动态封面总开关：关掉时停掉横移循环并归零；重新开启且详情已就绪时恢复横移。
  /// `_breathe` 与歌手页一致不再 repeat，避免全屏底色每帧重绘拖累底栏玻璃重采样。
  void _syncArtMotion() {
    final animated = SkinScope.maybeOf(context)?.animatedArt ?? true;
    if (!animated || Motion.reduced(context)) {
      for (final c in <AnimationController>[_pan, _breathe]) {
        if (c.isAnimating) c.stop();
        if (c.value != 0) c.value = 0;
      }
      return;
    }
    if (_detail != null && !_pan.isAnimating) {
      _pan.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _scrollOffset.dispose();
    _enter.dispose();
    _pan.dispose();
    _breathe.dispose();
    // 页面自己造的服务才由页面关；注入的测试服务寿命归调用方。
    if (widget.service == null) _service.dispose();
    super.dispose();
  }

  /// 整页底色来自封面主色：只问「这张图是什么颜色」，明度与饱和度在版面上
  /// 重新定标（见 [TintFace]）。取不到（空地址 / 403 / 超时）就保持兜底色。
  Future<void> _loadTintUrl(String rawUrl, int gen) async {
    if (rawUrl.isEmpty) return;
    final c = await CoverSampler.dominantFromUrl(albumArtworkUrl(rawUrl));
    if (!mounted || c == null || gen != _loadGen) return;
    setState(() => _tint = c);
  }

  Future<void> _load({bool force = false}) async {
    final gen = ++_loadGen;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await _service.load(widget.playlist, force: force);
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
      // 封面/标题在骨架屏里已经显示：数据回来时保持稳定，不再重置到
      // opacity 0 再淡入（问题 #11）。只有首屏没有封面时才播入场。
      if (widget.playlist.cover.isEmpty) {
        _enter.forward(from: 0);
      } else {
        _enter.value = 1;
      }
      if (!Motion.reduced(context) &&
          (SkinScope.maybeOf(context)?.animatedArt ?? true)) {
        _pan.repeat(reverse: true);
        // `_breathe` 不再 repeat（与 ArtistPage 一致）：背景呼吸会每帧改全屏底色、
        // 迫使底栏液态玻璃逐帧重采样。
      }
      // 详情封面与列表项不是同一张时补采一次，头图换图底色也跟着换。
      if (detail.profile.cover.isNotEmpty &&
          detail.profile.cover != widget.playlist.cover) {
        unawaited(_loadTintUrl(detail.profile.cover, gen));
      }
    } catch (_) {
      if (!mounted || gen != _loadGen) return;
      // 刷新失败时页面上还有旧详情：不能整页换成错误占位，只弹一句说明。
      if (_detail != null) {
        setState(() => _loading = false);
        showToast('取专辑资料失败，稍后再试');
      } else {
        setState(() {
          _loading = false;
          _error = '取专辑资料失败，稍后再试';
        });
      }
    }
  }

  /// 落盘用的那一条：详情回来了就带上歌手/日期/曲目数，没回来先用列表项字段。
  LibraryEntry get _entry {
    final p = _detail?.profile;
    final mid = widget.playlist.mid;
    return LibraryEntry(
      kind: LibraryKind.album,
      sourceId: widget.playlist.source.id,
      id: mid.isNotEmpty ? mid : '${widget.playlist.id}',
      name: p?.name.isNotEmpty == true ? p!.name : widget.playlist.name,
      cover: p?.cover.isNotEmpty == true ? p!.cover : widget.playlist.cover,
      artist: p?.artist ?? '',
      date: p?.date ?? '',
      trackCount: p?.trackCount ?? widget.playlist.trackCount,
      quality: widget.playlist.quality,
    );
  }

  Future<void> _loadFavorite() async {
    try {
      final saved = await LibraryStore.contains(_entry);
      if (!mounted) return;
      setState(() => _favorite = saved);
    } catch (_) {
      // 收藏只是本地记号，读不出来就当没收藏。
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
    // 一次点亮两处：本机收藏夹 + 网易云账号。以前是两枚胶囊，同一件事按两下，
    // 与「我喜欢」直连账号的做法也对不上。
    var msg = next ? '已收藏到音乐库' : '已取消收藏';
    try {
      final saved = await LibraryStore.toggle(_entry);
      if (!mounted) return;
      if (saved != next) setState(() => _favorite = saved);
      final cb = widget.onAccountFavorite;
      final id = int.tryParse(
        widget.playlist.mid.isNotEmpty
            ? widget.playlist.mid
            : '${widget.playlist.id}',
      );
      if (saved == next &&
          cb != null &&
          widget.playlist.source.id == 'wy' &&
          id != null &&
          id > 0) {
        final r = await cb(id, saved);
        // 没登录或站方拒了就只报本机那句，不把半套成功说成整套成功。
        if (r.contains('网易云账号')) {
          msg = next ? '$msg · 已同步网易云' : '已取消收藏 · 已同步网易云';
        } else if (r.contains('登录')) {
          msg = '$msg · 未登录网易云，只存本机';
        }
      }
    } catch (_) {
      if (mounted) setState(() => _favorite = !next);
      // 写盘失败不能接着报「已收藏」：把文案改成实情。
      msg = '收藏失败，请稍后重试';
    } finally {
      if (mounted) setState(() => _accountBusy = false);
      showToast(msg);
    }
  }

  void _downloadAll() {
    final songs = _detail?.songs ?? const <MusicSong>[];
    if (songs.isEmpty) return;
    widget.onDownloadAll?.call(songs);
    showToast('已加入下载队列 · ${songs.length} 首');
  }

  Future<void> _play(MusicSong song, {bool shuffle = false}) async {
    final detail = _detail;
    if (_busy || detail == null || detail.songs.isEmpty) return;
    // 拦截要针对实际起播曲：随机模式下先洗牌，再检查洗出来的第一首，
    // 不能只查传进来的 song —— 否则咪咕曲会在状态写完后才开始播，
    // 拦截时机错位。这里在 setState 之前完成全部拦截。
    final songs = shuffle
        ? ([...detail.songs]..shuffle(math.Random()))
        : detail.songs;
    final currentSong = shuffle ? songs.first : song;
    if (currentSong.source == MusicPlatform.migu) {
      showToast('咪咕没有试听地址');
      return;
    }
    setState(() => _busy = true);
    try {
      final books = [for (final s in songs) musicBook(s)];
      final current = musicBook(currentSong);
      widget.state.adoptRemote(current);
      widget.state.adoptMany(books);
      widget.state.queue.setList(
        [for (final b in books) QueueItem(b.id, 1)],
        startAt: shuffle ? 0 : songs.indexOf(song),
        shuffle: shuffle,
      );
      await widget.onOpenBook(current.id);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final size = MediaQuery.sizeOf(context);
    final topInset = MediaQuery.paddingOf(context).top;
    // Apple 的专辑封面是居中的近方大卡（约页宽 74%），两侧给色面留呼吸。
    final cardSide = math.min(size.width * 0.74, 320.0);
    // 整页取色底 + 全白字：把子树钉成深色，Ios 控件自动走深色 token。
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
          builder: (context, animatedTint, child) => AnimatedBuilder(
            animation: _breathe,
            builder: (context, innerChild) {
              final reduced =
                  Motion.reduced(context) ||
                  (SkinScope.maybeOf(context)?.animatedArt ?? true) == false;
              final b = reduced ? 0.0 : math.sin(_breathe.value * math.pi * 2);
              final lift = b * 0.016;
              final face = TintFace(animatedTint ?? _tint);
              Color breathe(double l) =>
                  Color.lerp(face.tone(l + lift), Colors.white, b * 0.015)!;
              return DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [breathe(0.48), breathe(0.36), breathe(0.26)],
                    stops: const [0.0, 0.55, 1.0],
                  ),
                ),
                child: innerChild,
              );
            },
            child: child,
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: detail == null
                    ? _error != null
                          ? Padding(
                              padding: EdgeInsets.only(top: topInset),
                              child: _placeholder(true, _error),
                            )
                          : DetailLoadingSkeleton(
                              coverUrl: albumArtworkUrl(widget.playlist.cover),
                              title: widget.playlist.name,
                              subtitle: widget.playlist.trackCount > 0
                                  ? '${widget.playlist.source.label} · ${widget.playlist.trackCount} 首'
                                  : widget.playlist.source.label,
                              coverSize: cardSide,
                              topInset: topInset,
                              headerTitleSize: 30,
                              headerTitleLineHeight: 36,
                              headerHorizontal: 28,
                            )
                    : RepaintBoundary(
                        child: CustomScrollView(
                        controller: _scroll,
                        physics: const BouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        // 预缓存视口外 500dp：惯性滚动进入新区域时卡片已挂载，
                        // 不会出现空白帧；与滚动偏移钳位配合降低重建压力。
                        scrollCacheExtent: ScrollCacheExtent.pixels(500),
                        slivers: [
                          SliverPadding(
                            padding: EdgeInsets.only(top: topInset + 14),
                            sliver: SliverList.list(
                              children: [
                                _cover(detail.profile, cardSide),
                                const SizedBox(height: 22),
                                _identity(detail),
                                const SizedBox(height: 20),
                                _actions(detail),
                                const SizedBox(height: 22),
                                if (detail.profile.desc.trim().isNotEmpty) ...[
                                  _description(detail.profile.desc),
                                  const SizedBox(height: 18),
                                ],
                                IosSectionHeader(
                                  detail.songs.isEmpty
                                      ? '歌曲'
                                      : '歌曲 ${detail.songs.length}',
                                ),
                                if (detail.songs.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: MeiloSkin.pagePad,
                                    ),
                                    child: IosFooterText('暂无曲目'),
                                  ),
                              ],
                            ),
                          ),
                          if (detail.songs.isNotEmpty)
                            // Apple 的曲目直接坐在色面上，按可见范围创建。
                            IosGroupedSliver(
                              dark: true,
                              color: Colors.transparent,
                              dividerColor: Colors.white.withValues(
                                alpha: 0.10,
                              ),
                              itemCount: detail.songs.length,
                              itemBuilder: (context, index) =>
                                  _songRow(detail.songs[index], index),
                            ),
                          SliverToBoxAdapter(child: _albumFooter(detail)),
                          // 底栏高度运行时实测：订阅后迷你条出现/消失时
                          // 留白立刻跟上，最后一首不会被玻璃压住。
                          ListenableBuilder(
                            listenable: widget.state.structuralChanges,
                            builder: (context, _) => SliverToBoxAdapter(
                              key: const ValueKey<String>(
                                'album-bottom-spacer',
                              ),
                              child: SizedBox(
                                // 常驻底栏（问题 #7）：按实测栏高让出最后一行的位置。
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
    );
  }

  /// Apple Music 风格的专辑底注：发行日期 + 「N 首歌曲、XX 分钟」+ 来源说明。
  ///
  /// 只写真实拿到的字段：没有日期就不写第一行，没有时长就只写「N 首歌曲」。
  Widget _albumFooter(AlbumDetail detail) {
    final tracking = iosTracking(context);
    final songs = detail.songs;
    final totalSeconds = songs.fold<int>(
      0,
      (sum, song) => sum + (song.seconds > 0 ? song.seconds : 0),
    );
    final duration = formatAlbumDuration(totalSeconds);
    final summary = <String>[
      '${songs.length} 首歌曲',
      if (duration.isNotEmpty) duration,
    ].join('、');
    final source = detail.profile.source.label;
    return Padding(
      key: const ValueKey('album-footer-summary'),
      padding: const EdgeInsets.fromLTRB(
        MeiloSkin.pagePad,
        18,
        MeiloSkin.pagePad,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (detail.profile.date.isNotEmpty)
            Text(
              detail.profile.date,
              style: MeiloType.footnote(tracking)
                  .copyWith(color: Colors.white.withValues(alpha: 0.62)),
            ),
          const SizedBox(height: 4),
          Text(
            summary,
            style: MeiloType.withTabular(
              MeiloType.footnote(tracking)
                  .copyWith(color: Colors.white.withValues(alpha: 0.78)),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '来源 · $source',
            style: MeiloType.footnote(tracking)
                .copyWith(color: Colors.white.withValues(alpha: 0.62)),
          ),
        ],
      ),
    );
  }

  /// 平时只飘着几颗玻璃圆（返回 / 下载 / 刷新）；滚过封面后底衬渐显、居中
  /// 标题落位。静止态不挂载标题文本，正文里的专辑名仍是唯一一份。
  Widget _topBar(double topInset) {
    final songs = _detail?.songs ?? const <MusicSong>[];
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: DetailScrollTopBar(
        scrollOffset: _scrollOffset,
        topInset: topInset,
        title: _detail?.profile.name.isNotEmpty == true
            ? _detail!.profile.name
            : widget.playlist.name,
        titleKey: const ValueKey('album-topbar-title'),
        backdropKey: const ValueKey('album-topbar-backdrop'),
        tintFace: _face,
        leading: _glassCircle(
          key: const ValueKey('album-back'),
          label: '返回',
          icon: AppIcons.playlistBack,
          onTap: widget.onClose,
        ),
        trailing: <Widget>[
          _glassCircle(
            key: const ValueKey('album-favorite'),
            label: _favorite ? '已收藏' : '收藏到音乐库',
            icon: _favorite ? AppIcons.heartFilled : AppIcons.heartOutline,
            iconColor: _favorite ? const Color(0xFFFF6B81) : Colors.white,
            onTap: _toggleFavorite,
          ),
          if (widget.onDownloadAll != null) ...[
            const SizedBox(width: 8),
            _glassCircle(
              key: const ValueKey('album-download'),
              label: '下载全部',
              icon: AppIcons.download,
              onTap: songs.isEmpty ? null : _downloadAll,
            ),
          ],
          const SizedBox(width: 8),
          _glassCircle(
            key: const ValueKey('album-refresh'),
            label: '刷新',
            icon: AppIcons.refresh,
            onTap: _loading ? null : () => _load(force: true),
          ),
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

  /// 居中大封面：进场时从 1.06 推近到 1.0，停住后极慢横移（Ken Burns）。
  /// 投影只落在这张卡的外圈。
  Widget _cover(AlbumProfile p, double side) {
    final rawUrl = p.cover.isNotEmpty ? p.cover : widget.playlist.cover;
    final url = albumArtworkUrl(rawUrl);
    return DetailScrollBuilder(
      offset: _scrollOffset,
      select: detailCoverOverscrollScale,
      builder: (context, scale, _) {
        final reduced = Motion.reduced(context);
        return Transform.scale(
          key: const ValueKey('album-cover-overscroll'),
          scale: reduced ? 1.0 : scale,
          alignment: Alignment.bottomCenter,
          child: Center(
            child: AnimatedBuilder(
              animation: _heroMotion,
              builder: (context, child) {
                final artReduced =
                    Motion.reduced(context) ||
                    (SkinScope.maybeOf(context)?.animatedArt ?? true) == false;
                final t = artReduced
                    ? 1.0
                    : Motion.enter.transform(_enter.value.clamp(0.0, 1.0));
                final pan = artReduced ? 0.0 : (_pan.value - 0.5) * 0.02;
                return Opacity(
                  opacity: t.clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(pan * side, 0),
                    child: Transform.scale(
                      scale: 1.06 - 0.06 * t,
                      child: child,
                    ),
                  ),
                );
              },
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
                child: CoverArt(url: url, size: side, radius: 14),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 名字块：专辑名（30dp 白）→ 艺人 · 平台 → 日期 · N 首 → 音质牌。
  Widget _identity(AlbumDetail detail) {
    final p = detail.profile;
    final tracking = iosTracking(context);
    final count = p.trackCount > 0 ? p.trackCount : detail.songs.length;
    final who = <String>[
      if (p.artist.isNotEmpty) p.artist,
      p.source.label,
    ].join(' · ');
    final when = <String>[
      if (p.date.isNotEmpty) p.date,
      if (count > 0) '$count 首',
    ].join(' · ');
    final quality = widget.playlist.quality;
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
              p.name,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: MeiloType.style(
                size: 30,
                lineHeight: 36,
                weight: FontWeight.w700,
                color: Colors.white,
                tracking: tracking,
              ),
            ),
          ),
          if (who.isNotEmpty) ...[
            const SizedBox(height: 8),
            if (p.artist.isNotEmpty && widget.onOpenArtist != null)
              _artistLink(p, tracking)
            else
              Text(
                who,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeiloType.footnote(tracking)
                    .copyWith(color: Colors.white.withValues(alpha: 0.78)),
              ),
          ],
          if (when.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              when,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeiloType.footnote(tracking)
                  .copyWith(color: Colors.white.withValues(alpha: 0.60)),
            ),
          ],
          if (quality.isNotEmpty) ...[
            const SizedBox(height: 8),
            _qualityBadge(quality),
          ],
        ],
      ),
    );
  }

  /// 专辑头部那行「艺人 · 平台」里，艺人名字可点进歌手页（Apple Music 的做法）。
  /// 保留一整个 `Text(p.artist)`，既让老测试 `find.text(p.artist)` 命中，
  /// 也保证有/无回调两种情况下文字一样清晰。
  Widget _artistLink(AlbumProfile p, double tracking) {
    final style = MeiloType.footnote(tracking)
        .copyWith(color: Colors.white.withValues(alpha: 0.78));
    return Semantics(
      button: true,
      label: '查看艺人 ${p.artist}',
      child: Pressable(
        key: const ValueKey<String>('album-artist-link'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          final src =
              MusicSearchSource.tryOfPlatform(p.source) ??
              MusicSearchSource.netease;
          widget.onOpenArtist!(
            MusicSearchRow(
              kind: MusicSearchKind.artist,
              source: src,
              id: 'album:${p.artist}',
              title: p.artist,
              subtitle: '',
              cover: p.cover,
            ),
          );
        },
        builder: (context, pressed) => Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Flexible(
              child: Text(
                p.artist,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style.copyWith(
                  color: pressed ? Colors.white : style.color,
                  decoration: TextDecoration.underline,
                  decorationColor: Colors.white.withValues(alpha: 0.35),
                ),
              ),
            ),
            const SizedBox(width: 3),
            Icon(
              AppIcons.chevronRight,
              size: 14,
              color: Colors.white.withValues(alpha: 0.60),
            ),
            Text(' · ${p.source.label}', style: style),
          ],
        ),
      ),
    );
  }

  /// Apple Music 双等宽胶囊：播放 / 随机播放。收藏已移入顶栏玻璃圆钮，
  /// 这里的几何与 DetailLoadingSkeleton 的双宽骨架严丝合缝。
  Widget _actions(AlbumDetail detail) {
    final enabled = detail.songs.isNotEmpty && !_busy;
    return DetailPlayShuffleBar(
      playKey: const ValueKey('album-play'),
      shuffleKey: const ValueKey('album-shuffle'),
      onPlay: enabled ? () => _play(detail.songs.first) : null,
      onShuffle: enabled
          ? () => _play(detail.songs.first, shuffle: true)
          : null,
    );
  }

  /// 音质牌：白描边 + 白字。色面上用 accent 会糊成一团，Apple 的 Lossless
  /// 也是素白标。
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

  Widget _description(String desc) {
    final tracking = iosTracking(context);
    final style = MeiloType.footnote(tracking)
        .copyWith(color: Colors.white.withValues(alpha: 0.72), height: 1.5);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: LayoutBuilder(
        builder: (context, box) {
          // 两行装得下就不摆 MORE —— Apple 也只在标题被折掉时才给这颗按钮。
          final painter = TextPainter(
            text: TextSpan(text: desc, style: style),
            maxLines: 2,
            textDirection: TextDirection.ltr,
            // 大字号下 Text 会放大而裸 TextPainter 不会，导致漏判截断、MORE
            // 按钮消失；用同一档 textScaler 才能让 didExceedMaxLines 准确。
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: box.maxWidth);
          final overflows = painter.didExceedMaxLines;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedSize(
                duration: Motion.of(context, const Duration(milliseconds: 220)),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topLeft,
                child: Text(
                  desc,
                  maxLines: _expanded || !overflows ? null : 2,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
              if (overflows) ...[
                const SizedBox(height: 4),
                Pressable(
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
    );
  }

  /// Apple Music 标志性的右对齐等宽曲目序号：不再每行重复画同一张 44dp 封面。
  /// 当前正在播放的那首直接在槽位里放 EqualizerBars。
  Widget _songRow(MusicSong song, int index) {
    // 行内容只依赖结构字段（当前曲 / 播放状态 / 收藏），不读 position。
    return ListenableBuilder(
      listenable: widget.state.structuralChanges,
      builder: (context, _) => _songRowContent(song, index),
    );
  }

  Widget _songRowContent(MusicSong song, int index) {
    final tracking = iosTracking(context);
    final book = musicBook(song);
    final active = isActiveMusicTrack(widget.state, song: song);
    return Builder(
      builder: (rowContext) => AppleSwipeTrackRow(
        key: ValueKey<String>('album-swipe-row-${song.id}'),
        onPlayNext: () => _queueSong(song, next: true),
        onPlayLast: () => _queueSong(song, next: false),
        isFavorite: widget.state.isFaved(book.id),
        onToggleFavorite: () => _toggleSongFavorite(song, book),
        child: IosListRow(
          key: ValueKey<String>('album-song-row-${song.id}'),
          // 28dp 宽槽位：等宽数字右对齐，与 Apple Music 的曲目列同一视觉轴。
          leading: SizedBox(
            key: active
                ? const ValueKey<String>('album-track-index-eq')
                : const ValueKey<String>('album-track-index-number'),
            width: 28,
            child: active
                ? Center(
                    child: EqualizerBars(
                      key: const ValueKey<String>('active-equalizer-bars'),
                      width: 15,
                      height: 15,
                      color: Colors.white,
                      active: widget.state.playing,
                    ),
                  )
                : Text(
                    '${index + 1}',
                    textAlign: TextAlign.right,
                    style: MeiloType.style(
                      size: 14,
                      weight: FontWeight.w500,
                      color: Colors.white.withValues(alpha: 0.50),
                      tabular: true,
                    ),
                  ),
          ),
          title: song.name,
          titleColor: active ? Colors.white : null,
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

  /// 行尾那颗 ⋯：Apple 的曲目行右侧有它，点开是「下一首播放 / 加入播放
  /// 队列 / 下载」这一小组动作。按钮本身不带底色，只用 20dp 的白字形。
  Widget _songMenuButton(BuildContext anchor, MusicSong song) {
    return Pressable(
      key: ValueKey('album-song-menu-${song.id}'),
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

  /// 单曲分享：打开海报抽屉。
  Future<void> _shareSong(MusicSong song) {
    final cover = song.cover.isNotEmpty
        ? song.cover
        : (_detail?.profile.cover.isNotEmpty == true
              ? _detail!.profile.cover
              : widget.playlist.cover);
    return showSongShareSheet(
      context: context,
      title: song.name,
      artist: song.artist,
      coverUrl: cover,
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
    final Rect anchorRect = box.localToGlobal(Offset.zero) & box.size;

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

    final fallbackCover = _detail?.profile.cover.isNotEmpty == true
        ? _detail!.profile.cover
        : widget.playlist.cover;
    await showIosContextMenu(
      context: context,
      dark: true,
      anchorRect: anchorRect,
      surfaceTint: _tint,
      preview: IosContextPreviewCard(
        dark: true,
        coverUrl: song.cover.isNotEmpty ? song.cover : fallbackCover,
        title: song.name,
        subtitle: song.subtitleCompact.isEmpty ? null : song.subtitleCompact,
        surfaceTint: _tint,
      ),
      actions: actions,
    );
  }

  /// 单曲入队。先把这本书落进内存库（[AppState.setBook] 会按 db 校验 id，
  /// 没入库的 id 会被静默丢掉），再决定插到当前项后面还是队尾。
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
}
