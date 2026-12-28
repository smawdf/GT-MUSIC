import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' show GlassBackdropGroup;

import '../artist_detail.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../core/net_image.dart';
import '../core/skin_controller.dart';
import '../models.dart';
import '../music_feed.dart';
import '../music_book.dart';
import '../library_store.dart';
import '../music_platform.dart';
import '../music_search_rows.dart';
import '../palette.dart';
import '../queue.dart';
import '../state.dart';
import 'add_to_playlist_sheet.dart';
import 'common.dart';
import 'detail_loading_skeleton.dart';
import 'detail_scroll_header.dart';
import 'snap_row.dart';
import 'ios/app_icons.dart';
import 'ios/context_menu.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';
import 'ios/sheet.dart';
import 'ios/swipe_track_row.dart';
import 'tint_face.dart';
import 'toast.dart';
import 'song_share_sheet.dart';

/// 把歌手头像换成能当整页底图的大图。
///
/// 各家图床各有自己的尺寸口子：网易云是 `?param=1024y1024`、酷狗是路径里的
/// `{size}` 或 `/softhead/1024/`、酷我是 `/starheads/1000/`、QQ 是
/// `T001R800x800M000`。头像小图铺满整宽会糊成一片，所以这里统一升到超清大图。
@visibleForTesting
String artistArtworkUrl(String url) {
  if (url.isEmpty) return url;
  if (url.contains('{size}')) {
    url = url.replaceAll('{size}', '1024');
  }
  if (url.contains('kugou.com')) {
    url = url
        .replaceAll(RegExp(r'/softhead/\d+/'), '/softhead/1024/')
        .replaceAll(RegExp(r'/stdmusic/\d+/'), '/stdmusic/1024/');
  }
  if (url.contains('music.126.net')) {
    if (url.contains('param=')) {
      url = url.replaceAll(RegExp(r'param=[^&]*'), 'param=1024y1024');
    } else {
      url = url.contains('?') ? '$url&param=1024y1024' : '$url?param=1024y1024';
    }
  }
  if (url.contains('kuwo.cn')) {
    url = secureImageUrl(url);
    if (url.contains('starheads/')) {
      url = url.replaceAll(RegExp(r'/starheads/\d+/'), '/starheads/1000/');
    }
  }
  if (url.contains('gtimg.cn') || url.contains('qq.com')) {
    url = url
        .replaceAll(RegExp(r'T001R\d+x\d+M000'), 'T001R800x800M000')
        .replaceAll(RegExp(r'T002R\d+x\d+M000'), 'T002R800x800M000');
  }
  return url;
}

/// Apple 式惯性滚动，但内容不足一屏时不做橡皮筋。
///
/// [BouncingScrollPhysics] 在短页面（两首歌 + 一张专辑）里会把整页内容当成
/// overscroll 一起拖走，返回键 / 播放键跟着消失；页面不是瀑布流，这种
/// 「整页被拎起来」的手感不对。只在可滚动范围为零时夹回起点，其余情形
/// 保持 Bouncing 的原始惯性曲线。
class _BoundedBouncingScrollPhysics extends BouncingScrollPhysics {
  const _BoundedBouncingScrollPhysics({super.parent});

  @override
  BouncingScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _BoundedBouncingScrollPhysics(parent: buildParent(ancestor));

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    // 内容不足一屏时放行向下拉（头图弹性放大），但阻止把整页向上拖出视口。
    if (position.maxScrollExtent <= position.minScrollExtent && offset < 0) {
      return 0;
    }
    return super.applyPhysicsToUserOffset(position, offset);
  }
}

/// 艺术家页（形态对齐 Apple Music iOS 27 的歌手页）。
///
/// 整页是一块从头像里取出来的主色面（[_tone] 归一化明度/饱和度），满宽大图
/// 置顶、下缘溶进这块色面；名字**不压在图上**，落在图下方的色面上：
/// 34dp 白名 + 「别名 · 平台 · N 首歌曲 · M 张专辑」（这一行本身就是换源入口），
/// 再往下播放 / 随机双胶囊，横排专辑卡、曲目列表（热门 / 发布时间双排序，
/// 默认只摆 8 首预览）。
/// 页面子树整体钉成 dark（见 build），所以所有 Ios 行/卡自动是白字深底，
/// 列表卡再叠一层 6% 白，让色面透上来 —— 不是一摞不透明白卡。
///
/// 取数只在 [ArtistDetailService]：网易云与酷狗直接按 id 问，QQ / 酷我 / 咪咕
/// 的歌手行按名字去酷狗找同一个人，仍旧把这一页填满。换源走
/// [ArtistDetailService.switchSource]，换的只是这一页的数据，不新开一层页面。
class ArtistPage extends StatefulWidget {
  const ArtistPage({
    super.key,
    required this.row,
    required this.state,
    required this.onOpenBook,
    required this.onOpenPlaylist,
    required this.onClose,
    this.service,
    this.onAccountFavorite,
    this.onOpenArtist,
    this.onDownloadAll,
    this.onSearchArtist,
    this.onSearchSong,
  });

  final MusicSearchRow row;
  final AppState state;
  final Future<void> Function(String bookId) onOpenBook;
  final void Function(MusicPlaylist playlist) onOpenPlaylist;
  final VoidCallback onClose;

  /// 整批下载：顶栏 ⋯ 菜单的「下载当前列表曲目」与曲目行的「下载这首歌」都
  /// 走这一条。null 时两处入口都不出现（宿主没接下载器就别画点不动的键）。
  final Future<void> Function(List<MusicSong> songs)? onDownloadAll;

  /// 「搜索该歌手曲目」：把当前歌手名交给宿主的搜索页。
  final void Function(String artistName)? onSearchArtist;

  /// 「搜其他音源」：把「歌名 歌手」交给宿主的搜索页。
  final void Function(String query)? onSearchSong;

  /// 只给测试注入：默认打真实接口。
  final ArtistDetailService? service;

  /// 收藏到网易云账号；null 时不往账号侧同步（本机收藏照旧）。
  final Future<String> Function(int artistId, bool subscribe)?
  onAccountFavorite;

  /// 点「相似艺人」时打开下一位歌手页；不传就不挂点击。
  final void Function(MusicSearchRow row)? onOpenArtist;

  @override
  State<ArtistPage> createState() => _ArtistPageState();
}

class _ArtistPageState extends State<ArtistPage> with TickerProviderStateMixin {
  /// 头图进场 / 呼吸 / 横移合并流：一次构造长期复用，避免 AnimatedBuilder
  /// 每帧新建 Listenable.merge 并反复订阅三条 controller。
  late final Listenable _heroMotion;

  late final ArtistDetailService _service =
      widget.service ?? ArtistDetailService();

  /// 整页的滚动位置：只喂给顶部栏和大图（各自 AnimatedBuilder 里读），
  /// 不 setState —— 滚动时重建整页会把下面几百行曲目一起标记脏。
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _offset = ValueNotifier<double>(0);

  /// 进场：大图从 1.16 推近到 1.0、名字从下往上落位。一次性。
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 820),
  );

  /// 整页底色（Apple Music iOS 27 的做法：从歌手图里取一颗主色，铺满整页，
  /// 图和列表都坐在这片色面上，不再有「白色页面 + 深色大图」那道断层）。
  /// 取不到色时用中性深灰蓝兜底，白字照样读得清。
  Color _tint = const Color(0xFF2C3138);

  /// 停在大图上时的极慢呼吸（±1.8% 缩放，16 秒一个来回）。
  /// 只在这层页面上跑：进入艺术家页时底栏是被卸掉的（main.dart 的
  /// showBottomBars），所以没有玻璃在逐帧抓背景。
  late final AnimationController _drift = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 16),
  );

  /// Ken Burns 的横移：42 秒一个来回，幅度约 2.7% 图宽。和 [_drift] 的
  /// 缩放呼吸错开周期，两段正弦叠在一起就不会看出「同一个循环」。
  late final AnimationController _pan = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 42),
  );

  /// 取色面的明度呼吸：20 秒一个来回，±1.6% 明度。只动渐变，不动图，
  /// 代价接近于零；停了也就是一张静态色面。
  late final AnimationController _breathe = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 20),
  );
  ArtistDetail? _detail;
  String? _error;
  bool _busy = false;
  bool _favorite = false;
  bool _accountBusy = false;

  /// 简介卡「关于 ${...}」的 3 行折叠 / 展开状态。
  bool _aboutExpanded = false;

  /// 首屏加载的代号：换源 / 重试都会 ++，回来的旧结果整包丢弃。
  int _loadGen = 0;

  /// 换源的代号（与 [_loadGen] 分开）。
  ///
  /// 换源在**发起**时还不知道成不成；若那时就 ++ [_loadGen]，一次失败的换源
  /// 会把正在跑的 [_fillAlbums] 判成过期，而它的 `finally` 又要求
  /// `gen == _loadGen` 才肯把 `_albumsFilling` 放回 false —— 于是页面从此
  /// 再也不会续接专辑。这里只在 switchSource 真成功之后才作废旧代号。
  int _switchGen = 0;

  /// 正文曲目按排序口径分桶缓存：热门 / 最新各存一份，来回切不再回头打接口。
  final Map<ArtistSort, List<MusicSong>> _songsBySort =
      <ArtistSort, List<MusicSong>>{};

  /// 某个口径的「加载更多」是否已经到底（回来空表就收键）。
  final Map<ArtistSort, bool> _moreDoneBySort = <ArtistSort, bool>{};

  /// 当前曲目排序口径（热门 / 发布时间）。
  ArtistSort _songSort = ArtistSort.hot;

  /// 屏幕上**真正在展示**的那一桶曲目。
  ///
  /// 与 [_songSort]（按钮高亮的目标）分开：切到「发布时间」时按钮立刻响应，
  /// 但旧列表继续留在原地，等新桶回来再原子切换 —— 否则列表会先被清空成
  /// 「这家没给曲目」，专辑区块也跟着跳一下（问题 #12）。
  ArtistSort _displayedSongSort = ArtistSort.hot;

  /// 「发布时间」那一份还在路上：标题行右边留个静默的转圈位。
  bool _songSortLoading = false;

  /// 曲目列表是否已经点了「查看全部歌曲」。
  bool _songsExpanded = false;

  /// 曲目默认只摆前 8 首（Apple Music 的 Top Songs 预览位）。
  static const int _previewSongCount = 8;

  /// 曲目排序请求的代号：连点两个口径时只认最后一次。
  int _sortGen = 0;

  /// 专辑排序口径（只作用于横排；「最新发布」永远按日期取最新那张）。
  ArtistSort _albumSort = ArtistSort.hot;

  /// 正在跨平台换源：期间遮住 ⋯ 菜单与来源切换入口，避免叠着发请求。
  bool _switchingSource = false;

  /// 用户是否手动切过平台（手动切过就不再提示「已自动匹配」）。
  bool _manualSource = false;

  /// 相似艺人：首屏带回来或后来跨平台懒加载补上的那一份。
  List<SimilarArtist> _similar = const <SimilarArtist>[];

  bool _moreBusy = false;

  /// 「专辑」实际摆出来的那份：首屏 12 张 + 后台按 offset 续接的其余页。
  /// 以前只取首屏，歌手页永远停在 12 张（「专辑不全」就是这么来的）。
  List<ArtistAlbum> _albums = const <ArtistAlbum>[];
  bool _albumsFilling = false;
  bool _albumsDone = false;
  ValueListenable<TickerModeData>? _pageMode;
  Completer<void>? _visibleAgain;
  (List<ArtistAlbum>, ArtistAlbum?, ArtistSort)? _stripKey;
  List<ArtistAlbum> _sortedStripAlbums = const [];

  /// 屏幕上正在展示的那张「最新发布」。
  ///
  /// 与 [_albums] 解耦是 Issue #4 的根因修复：后台 [_fillAlbums] 每续接一页
  /// 都可能带来一张更新的专辑，若直接 `pickLatestRelease(_albums)`，封面每次
  /// 换人都会让 [CoverArt] 走一遍「清空 → 暗底 → 淡入」，整个「最新发布」卡
  /// 闪到分页结束。这里只在首包与全部续接完成后各定一次，中间绝不动它。
  ArtistAlbum? _displayedLatestAlbum;

  /// 屏幕上真正摆出来的那份曲目（不是截断到 8 首的预览份）。
  ///
  /// 新口径还在路上时继续展示上一桶，保证列表不清空、专辑区块不动。
  List<MusicSong> get _activeSongs =>
      _songsBySort[_displayedSongSort] ??
      _songsBySort[_songSort] ??
      const <MusicSong>[];

  /// 续接上限：够放几百张，防止某个源的 offset 不生效时原地打转。
  static const int _albumCap = 400;

  @override
  void initState() {
    super.initState();
    _heroMotion = Listenable.merge(<Listenable>[_enter, _drift, _pan]);
    _scroll.addListener(_onScroll);
    _load();
    // 搜索/榜单行自带头像：首帧先把主色采起来，不等详情接口（_load 已同步递增 _loadGen）。
    if (widget.row.cover.isNotEmpty) {
      unawaited(_loadTintUrl(widget.row.cover, _loadGen));
    }
    _loadFavorite();
    // 收藏可能在别处发生（音乐库 ❤️ / 专辑页）：订阅版本号随时同步爱心。
    LibraryStore.revision.addListener(_onLibraryRevision);
    // 从搜索页点进来时搜索框还握着焦点，键盘会跟着弹在艺术家页上。
    // 页面自己再收一次，确保任何入口进来都不带键盘。
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => FocusManager.instance.primaryFocus?.unfocus(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindPageMode();
    _syncArtMotion();
  }

  @override
  void activate() {
    super.activate();
    _bindPageMode();
  }

  // 订阅壳的退场/遮挡信号，不让整页因为 TickerMode 切换重新 build。
  void _bindPageMode() {
    final mode = TickerMode.getValuesNotifier(context);
    if (_pageMode == mode) return;
    _pageMode?.removeListener(_resumePage);
    _pageMode = mode..addListener(_resumePage);
    _resumePage();
  }

  void _resumePage() {
    if (_pageMode?.value.enabled ?? true) {
      _visibleAgain?.complete();
      _visibleAgain = null;
    }
  }

  // 保留正在等候的同一份结果。取消返回手势时原地继续，退出时释放等待。
  Future<void> _waitUntilVisible() async {
    while (mounted && _pageMode?.value.enabled == false) {
      await (_visibleAgain ??= Completer<void>()).future;
    }
  }

  /// 动态封面总开关：关掉时停掉漂移/横移/呼吸循环并归零；重新开启且详情就绪时恢复。
  void _syncArtMotion() {
    final animated = SkinScope.maybeOf(context)?.animatedArt ?? true;
    if (!animated || Motion.reduced(context)) {
      for (final c in <AnimationController>[_drift, _pan, _breathe]) {
        if (c.isAnimating) c.stop();
        if (c.value != 0) c.value = 0;
      }
      return;
    }
    if (_detail != null) {
      if (!_drift.isAnimating) _drift.repeat(reverse: true);
      if (!_pan.isAnimating) _pan.repeat(reverse: true);
    }
  }

  void _onScroll() {
    var raw = _scroll.hasClients ? _scroll.offset : 0.0;
    // 下拉弹性放大（v < 0）与头图折叠区间（0..560）精确更新；超过 560 后
    // 头栏已完全收起，钳位到 560，下方数百首热门歌曲滚动时顶栏零通知零重建。
    const double maxTrack = 560.0;
    if (raw > maxTrack) raw = maxTrack;
    // 亚像素抖动不通知：ballistic 尾巴会来回给 0.2、0.4。
    if ((raw - _offset.value).abs() > 0.5) _offset.value = raw;
  }

  @override
  void dispose() {
    _loadGen++;
    _switchGen++;
    _pageMode?.removeListener(_resumePage);
    _pageMode = null;
    _visibleAgain?.complete();
    _visibleAgain = null;
    LibraryStore.revision.removeListener(_onLibraryRevision);
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _offset.dispose();
    _enter.dispose();
    _drift.dispose();
    _pan.dispose();
    _breathe.dispose();
    // 页面自己造的服务才由页面关；注入的测试服务寿命归调用方。
    if (widget.service == null) _service.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_switchGen;
    final hadDetail = _detail != null;
    // 保留当前资料的在途排序和分页，刷新成功才使它们失效。
    if (!hadDetail) _loadGen++;
    // 刷新资料时要认**当前这位**：已经切到酷狗之后再点刷新，不能再拿进页面
    // 时那一行（可能是网易云 / QQ 的 id）把用户拽回原来的平台。
    final target = _currentRow;
    setState(() {
      _error = null;
      _switchingSource = false;
    });
    try {
      _service.preferredSources = <MusicSearchSource>[
        for (final p in MusicSources.resolve(
          enabledIds: widget.state.homeRecEnabledIds,
          orderIds: widget.state.homeRecOrderIds,
        ).order)
          ?MusicSearchSource.tryOfPlatform(p),
      ];
      final detail = await _service.load(target);
      await _waitUntilVisible();
      if (!mounted || request != _switchGen) return;
      if (hadDetail) _loadGen++;
      final gen = _loadGen;
      setState(() {
        _detail = detail;
        // 首屏只给「热门」这一桶；「最新」等用户点了才去取。
        _songsBySort
          ..clear()
          ..[ArtistSort.hot] = detail.songs;
        _moreDoneBySort
          ..clear()
          ..[ArtistSort.hot] = false;
        _songSort = ArtistSort.hot;
        _displayedSongSort = ArtistSort.hot;
        _songSortLoading = false;
        _songsExpanded = false;
        _albumSort = ArtistSort.hot;
        _manualSource = false;
        _moreBusy = false;
        _albums = detail.albums;
        // 首包只定一次「最新发布」；后续续接在 [_fillAlbums] 收尾时统一裁决。
        _displayedLatestAlbum = detail.albums.length > 1
            ? pickLatestRelease(detail.albums)
            : null;
        _albumsFilling = false;
        _albumsDone = false;
        _similar = detail.similarArtists;
      });
      if (!Motion.reduced(context) &&
          (SkinScope.maybeOf(context)?.animatedArt ?? true)) {
        _drift.repeat(reverse: true);
        _pan.repeat(reverse: true);
        // `_breathe` 不再 repeat：背景呼吸会每帧改全屏底色、逼底栏玻璃重抓。
      }
      // 加载完成时头图与名字**保持稳定**（问题 #11）：骨架屏里它们已经可见，
      // 再重置到 opacity 0 会先闪一下再淡入。只有首屏没有头像（骨架只能画
      // 灰块）时才播入场动效，此时新出现的才是真正的内容。
      if (!hadDetail && widget.row.cover.isEmpty) {
        _enter.forward(from: 0);
      } else {
        _enter.value = 1;
      }
      // 详情头像与行里那张不是同一张时补采一次。
      if (detail.profile.cover.isNotEmpty &&
          detail.profile.cover != widget.row.cover) {
        unawaited(_loadTintUrl(detail.profile.cover, gen));
      }
      // 首屏专辑已经上屏，剩下的在后台一页页补齐（不挡首屏，也不惊动用户）。
      unawaited(_fillAlbums(detail.profile, gen));
      // 收藏态要按**取回来的这位**重算一次：兜底匹配到酷狗时 `_entry` 的
      // source/id 全变了，只在 initState 里查一次的话，一个早就收藏过的歌手
      // 会显示成「未收藏」。详情已到手，顺手把合成 id / 旧平台记录升级成
      // 规范条目（问题 #14）。
      unawaited(_loadFavorite(upgrade: true));
      // 非网易云首屏拿不到相似艺人（要先跨平台找到同一个人）：后台慢慢补。
      if (detail.similarArtists.isEmpty &&
          detail.profile.source != MusicSearchSource.netease) {
        unawaited(_loadSimilarIfNeeded(detail.profile, gen));
      }
    } on ArtistUnavailable {
      await _waitUntilVisible();
      if (!mounted || request != _switchGen) return;
      // 页上已有详情（刷新失败）：不能整页换成错误占位，只弹一句。
      if (hadDetail) {
        showToast('暂未找到这位歌手的资料');
      } else {
        setState(() => _error = '暂未找到这位歌手的资料');
      }
    } catch (_) {
      await _waitUntilVisible();
      if (!mounted || request != _switchGen) return;
      if (hadDetail) {
        showToast('取歌手资料失败，稍后再试');
      } else {
        setState(() => _error = '取歌手资料失败，稍后再试');
      }
    }
  }

  /// 当前页应使用的那一行（刷新 / 收藏 / 置顶都以它为准）。
  ///
  /// 详情回来之后「source + id」可能已经跟入口行不同（跨平台换人）：
  /// 刷新与收藏都必须跟着换过去，而不是回到入口那一行。
  MusicSearchRow get _currentRow {
    final p = _detail?.profile;
    if (p == null) return widget.row;
    final qqMid = p.source == MusicSearchSource.qq
        ? (p.id.isNotEmpty && int.tryParse(p.id) == null
              ? p.id
              : widget.row.mid)
        : '';
    return MusicSearchRow(
      kind: MusicSearchKind.artist,
      source: p.source,
      id: p.id,
      mid: qqMid,
      title: p.name.isNotEmpty ? p.name : widget.row.title,
      subtitle: p.aliases,
      cover: p.cover.isNotEmpty ? p.cover : widget.row.cover,
    );
  }

  /// 跨平台补「相似艺人」：QQ / 酷狗 / 酷我的歌手页首屏是空的，这里在后台
  /// 静默补上（服务层自己会先按名字找到网易云的同一个人）。
  Future<void> _loadSimilarIfNeeded(ArtistProfile profile, int gen) async {
    try {
      final list = await _service.loadSimilar(profile);
      await _waitUntilVisible();
      if (!mounted || gen != _loadGen || list.isEmpty) return;
      setState(() => _similar = list);
    } catch (_) {
      // 相似艺人只是页尾的一排头像，挂了不弹错、不重试。
    }
  }

  /// 整页底色来自头像的主色：只问「这张图是什么颜色」，明度与饱和度在这里
  /// 按版面重新定标。取不到（空地址 / 403 / 超时）就保持中性深灰蓝。
  Future<void> _loadTintUrl(String rawUrl, int gen) async {
    final url = artistArtworkUrl(rawUrl);
    if (url.isEmpty) return;
    final c = await CoverSampler.dominantFromUrl(url);
    await _waitUntilVisible();
    if (!mounted || c == null || gen != _loadGen) return;
    setState(() => _tint = c);
  }

  /// 把主色归一化到一档固定明度和一档饱和度：原图可能雪白也可能墨黑，
  /// 归一化之后出来的一定是能压住白字的色面（Apple 那三台机器底色也是这么
  /// 拉平的）。饱和度按 0.86 放大再夹在 0.14–0.58：0.72/0.44 那档偏灰，
  /// 实机看着像「蒙了一层雾」，Apple 的色面明显更「厚」。
  Color _tone(double lightness) => TintFace(_tint).tone(lightness);

  LibraryEntry get _entry {
    final p = _detail?.profile;
    // 换源之后认的是**当前**这位（profile.source / profile.id），
    // 否则收藏下来的会是换源前那个平台的 id。
    final source = p?.source ?? widget.row.source;
    final activeId = (p?.id.trim().isNotEmpty ?? false) ? p!.id : widget.row.id;
    // QQ 歌手的数字 id 在曲目接口里没用，只认 singerMid。LibraryEntry 只有一个
    // id 字段，这里就把 mid 存进去；重开时 music_library_page / shelf 看到
    // source == qq 且 id 非数字，直接当 mid 传给详情服务。
    final isQq = source == MusicSearchSource.qq;
    final id = isQq && widget.row.mid.isNotEmpty && p == null
        ? widget.row.mid
        : activeId;
    return LibraryEntry(
      kind: LibraryKind.artist,
      sourceId: source.id,
      id: id,
      name: p?.name ?? widget.row.title,
      cover: p?.cover ?? widget.row.cover,
      aliases: p?.aliases ?? widget.row.subtitle,
      trackCount: p?.songCount ?? 0,
    );
  }

  /// 读取收藏态。歌手收藏跨平台按名字认（问题 #14）：从「收藏的歌手」点进来
  /// 时，入口行的 source/id 可能与本地记录不同，只比 key 会显示成未收藏。
  ///
  /// [upgrade] 在详情已经到手后置真：把 `album:...` / `replay:...` 这类合成 id
  /// 或旧平台记录就地升级成当前这位的规范条目。
  Future<void> _loadFavorite({bool upgrade = false}) async {
    final gen = _loadGen;
    try {
      final on = await LibraryStore.containsArtist(_entry);
      await _waitUntilVisible();
      if (!mounted || gen != _loadGen) return;
      if (_favorite != on) setState(() => _favorite = on);
      if (on && upgrade) {
        await LibraryStore.upgradeArtistEntry(_entry);
      }
    } catch (_) {
      // 收藏只是本地记号，读不出来就当没收藏。
    }
  }

  void _onLibraryRevision() {
    if (mounted) unawaited(_loadFavorite());
  }

  Future<void> _toggleFavorite() async {
    if (_accountBusy) return;
    HapticFeedback.selectionClick();
    final next = !_favorite;
    setState(() {
      _favorite = next;
      _accountBusy = true;
    });
    // 本机收藏夹与网易云账号一起写，跟专辑页/歌单页同一条口径。
    var msg = next ? '已收藏这位歌手' : '已取消收藏';
    try {
      final saved = await LibraryStore.toggleArtist(_entry);
      if (!mounted) return;
      if (saved != next) setState(() => _favorite = saved);
      final cb = widget.onAccountFavorite;
      final activeSource = _detail?.profile.source ?? widget.row.source;
      final id = int.tryParse(_detail?.profile.id ?? widget.row.id);
      if (saved == next &&
          cb != null &&
          activeSource.id == 'wy' &&
          id != null &&
          id > 0) {
        final r = await cb(id, saved);
        if (r.contains('网易云账号')) {
          msg = next ? '$msg · 已同步网易云' : '已取消收藏 · 已同步网易云';
        } else if (r.contains('登录')) {
          msg = '$msg · 未登录网易云，只存本机';
        }
      }
    } catch (_) {
      if (mounted) setState(() => _favorite = !next);
      // 写盘失败不能接着报「已收藏」。
      msg = '收藏失败，请稍后重试';
    } finally {
      if (mounted) setState(() => _accountBusy = false);
      showToast(msg);
    }
  }

  Future<void> _play(MusicSong song) async {
    // 必须用整份已加载的曲目（首屏 + 后来加载的每一页）：只有第一页时点第 2
    // 页的歌 indexOf 会是 -1，队列还会把已加载的后续曲目全丢掉。预览折叠到
    // 8 首只影响画多少行，不影响队列 —— 播一首就是整份入队。
    final songs = _activeSongs;
    if (_busy || songs.isEmpty) return;
    setState(() => _busy = true);
    try {
      final book = musicBook(song);
      widget.state.adoptRemote(book);
      if (songs.length > 1) {
        final books = [for (final s in songs) musicBook(s)];
        widget.state.adoptMany(books);
        final startAt = songs.indexOf(song);
        widget.state.queue.setList(
          [for (final b in books) QueueItem(b.id, 1)],
          startAt: startAt >= 0 ? startAt : 0,
          shuffle: false,
        );
      } else {
        // 单曲歌手：必须显式换掉整份旧队列，否则 onOpenBook 的 syncExternal
        // 只挪指针，上一份歌单/专辑还会留在队列里继续播。
        widget.state.queue.setSingle(book.id, 1);
      }
      await widget.onOpenBook(book.id);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 随机播放：整张曲目（含所有已加载的分页）入队、把队列切成随机顺序，
  /// 从随机一首起播。
  Future<void> _playShuffled() async {
    final songs = _activeSongs;
    if (_busy || songs.isEmpty) return;
    setState(() => _busy = true);
    try {
      final books = [for (final s in songs) musicBook(s)];
      final start = math.Random().nextInt(books.length);
      widget.state.adoptRemote(books[start]);
      widget.state.adoptMany(books);
      widget.state.queue.setList(
        [for (final b in books) QueueItem(b.id, 1)],
        startAt: start,
        shuffle: true,
      );
      await widget.onOpenBook(books[start].id);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 「加载更多」：在当前口径下再要一页曲目，接到这一桶的尾巴上。
  ///
  /// 热门 / 最新各有一份缓存与各有一个「到底了」的标记；回来空表就把那行键
  /// 收起来，不留一颗按了没反应的键。
  Future<void> _loadMore() async {
    final detail = _detail;
    if (detail == null || _moreBusy) return;
    final sort = _displayedSongSort;
    if (_moreDoneBySort[sort] ?? false) return;
    final gen = _loadGen;
    setState(() => _moreBusy = true);
    try {
      final current = _songsBySort[sort] ?? const <MusicSong>[];
      final next = await _service.songsBySort(
        detail.profile,
        sort: sort,
        offset: current.length,
        albums: _albums,
      );
      await _waitUntilVisible();
      if (!mounted || gen != _loadGen || sort != _displayedSongSort) return;
      setState(() {
        if (next.isEmpty) {
          _moreDoneBySort[sort] = true;
        } else {
          final seen = <String>{for (final s in current) s.playRid};
          _songsBySort[sort] = <MusicSong>[
            ...current,
            ...next.where((s) => seen.add(s.playRid)),
          ];
        }
      });
    } catch (_) {
      // 取不回来就留着那行键，用户还能再点一次。
    } finally {
      await _waitUntilVisible();
      if (mounted && gen == _loadGen) setState(() => _moreBusy = false);
    }
  }

  /// 切换曲目排序口径（热门 / 发布时间）。
  ///
  /// 已经取过的口径直接切缓存（瞬时，不闪转圈）；第一次点「发布时间」才去
  /// 打接口，服务端没给时间排序时由服务层按专辑发行日期在客户端兜底。
  Future<void> _setSongSort(ArtistSort next) async {
    if (next == _songSort) return;
    final detail = _detail;
    if (detail == null) return;
    HapticFeedback.selectionClick();
    if (_songsBySort.containsKey(next)) {
      // 已经取过：即时切缓存。++_sortGen 让还在路上的上一次请求作废，
      // 免得它晚到一步又把屏上的桶换回去。
      _sortGen++;
      setState(() {
        _songSort = next;
        _displayedSongSort = next;
        _songSortLoading = false;
        _songsExpanded = false;
      });
      return;
    }
    final gen = ++_sortGen;
    final loadGen = _loadGen;
    // 按钮立刻高亮（_songSort = next），但 _displayedSongSort 不动：
    // 新桶回来之前列表继续显示旧桶，不出现空态、专辑区块也不跳。
    // 折叠态也不在请求前收：`_songsExpanded = false` 若先提交，用户会先看到
    // 「热门」的展开列表被收起、再看到新桶上屏，中间闪一下。
    setState(() {
      _songSort = next;
      _songSortLoading = true;
    });
    try {
      final list = await _service.songsBySort(
        detail.profile,
        sort: next,
        offset: 0,
        albums: _albums,
      );
      await _waitUntilVisible();
      if (!mounted || gen != _sortGen || loadGen != _loadGen) return;
      final hot = _songsBySort[ArtistSort.hot] ?? const <MusicSong>[];
      // 服务端没给时间排序（回来空表）时，用已到手的热门列表按专辑发行日期
      // 重排一遍 —— 用户点了「发布时间」就该看见日期序，而不是一片空白。
      final empty = list.isEmpty;
      final songs = empty && hot.isNotEmpty
          ? sortArtistSongsByDateFallback(hot, _albums)
          : list;
      setState(() {
        _songsBySort[next] = songs;
        _moreDoneBySort[next] = empty;
        _songSortLoading = false;
        // 数据到手才原子切屏：列表、排序标题、折叠态与「加载更多」一起换过去。
        _songsExpanded = false;
        _displayedSongSort = next;
      });
    } catch (_) {
      await _waitUntilVisible();
      if (!mounted || gen != _sortGen || loadGen != _loadGen) return;
      final hot = _songsBySort[ArtistSort.hot] ?? const <MusicSong>[];
      setState(() {
        _songSortLoading = false;
        if (hot.isNotEmpty) {
          _songsBySort[next] = sortArtistSongsByDateFallback(hot, _albums);
          _moreDoneBySort[next] = true;
          _songsExpanded = false;
          _displayedSongSort = next;
        } else {
          // 连兜底都没有：按钮退回热门，屏幕上的列表从头到尾没动过。
          _songSort = ArtistSort.hot;
        }
      });
      // 只有真的换成了「按发行日期排的兜底列表」才报这句；连兜底都没有时
      // 报「已排序」就是撒谎。
      if (hot.isNotEmpty) showToast('已按专辑发行日期排序');
    }
  }

  /// 把首屏之后的专辑一页页续上。
  ///
  /// 停止条件取「某页不满 [ArtistDetailService.albumPageSize] 或为空」—— 不依赖
  /// 各家是否可靠地报 albumCount（QQ 的 total 有时缺）；offset 不生效时靠
  /// 「新页没有新条目」兜底，最多 [_albumCap] 张。
  Future<void> _fillAlbums(ArtistProfile profile, int gen) async {
    if (_albumsFilling || _albumsDone) return;
    _albumsFilling = true;
    try {
      while (mounted &&
          gen == _loadGen &&
          !_albumsDone &&
          _albums.length < _albumCap) {
        await _waitUntilVisible();
        if (!mounted || gen != _loadGen) return;
        final next = await _service.moreAlbums(profile, offset: _albums.length);
        await _waitUntilVisible();
        if (!mounted || gen != _loadGen) return;
        if (next.isEmpty) {
          _albumsDone = true;
          break;
        }
        final seen = <String>{for (final a in _albums) _albumKey(a)};
        final added = <ArtistAlbum>[
          for (final a in next)
            if (seen.add(_albumKey(a))) a,
        ];
        if (added.isEmpty) {
          // 同一页又回来了（有的口子不认 offset）：别再打转。
          _albumsDone = true;
          break;
        }
        setState(() => _albums = <ArtistAlbum>[..._albums, ...added]);
        if (next.length < ArtistDetailService.albumPageSize) {
          _albumsDone = true;
          break;
        }
      }
    } catch (_) {
      // 续接失败就保留已拿到的：首屏照常可用，不为「更多专辑」报错。
    } finally {
      await _waitUntilVisible();
      if (mounted && gen == _loadGen) {
        _albumsFilling = false;
        // 分页过程里**绝不**改动「最新发布」，等全部拉完才在这里裁决一次。
        await _commitLatestAlbum(gen);
      }
    }
  }

  /// 分页收尾时把「最新发布」和已拿到的全量专辑对齐 —— 每次续接最多一次。
  ///
  /// 换图前先 [precacheImage] 预热新封面，再单次 `setState`；配合 [AnimatedSwitcher]
  /// 只留一次柔和交叉过渡，不会中途反复闪白 / 闪黑（Issue #4）。
  Future<void> _commitLatestAlbum(int gen) async {
    if (!mounted || gen != _loadGen) return;
    final finalLatest = _albums.length > 1 ? pickLatestRelease(_albums) : null;
    if (!_isDifferentAlbum(_displayedLatestAlbum, finalLatest)) return;
    // 预热失败的封面照常交给 CoverArt 自己重试：这里只负责「到位再换」。
    final url = _latestCoverUrl(finalLatest);
    if (url.isNotEmpty) {
      try {
        // 和「最新发布」卡里的 CoverArt(size: 84) 用同一把缓存键：按物理像素
        // 要缩略图、带网易云 UA、按 decodePx 解码，预热完直接命中 ImageCache，
        // 不会先把多 MB 原图塞进缓存再被卡片重新拉一遍。
        const cardSize = 84.0;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final decodePx = (cardSize * dpr).round();
        final sizedUrl = coverRequestUrl(url, px: decodePx);
        final provider = ResizeImage.resizeIfNeeded(
          decodePx,
          null,
          CachedNetworkImageProvider(
            sizedUrl,
            headers: imageHeadersFor(sizedUrl),
          ),
        );
        await precacheImage(provider, context).catchError((_) {});
      } catch (_) {
        // 静默：网络图取不到不影响卡片照常显示。
      }
    }
    await _waitUntilVisible();
    if (!mounted || gen != _loadGen) return;
    setState(() => _displayedLatestAlbum = finalLatest);
  }

  String _latestCoverUrl(ArtistAlbum? album) {
    if (album == null) return '';
    if (album.cover.isNotEmpty) return album.cover;
    final profileCover = _detail?.profile.cover ?? '';
    return profileCover.isNotEmpty ? profileCover : widget.row.cover;
  }

  static bool _isDifferentAlbum(ArtistAlbum? a, ArtistAlbum? b) {
    if (identical(a, b)) return false;
    if (a == null || b == null) return a != b;
    if (a.mid.isNotEmpty || b.mid.isNotEmpty) {
      return a.mid != b.mid || a.name != b.name;
    }
    return a.id != b.id || a.name != b.name;
  }

  static String _albumKey(ArtistAlbum a) =>
      a.mid.isNotEmpty ? 'm:${a.mid}' : 'i:${a.id}|${a.name}';

  /// 档案行说「591 首歌曲」，列表只摆了一屏：剩下的数就印在这行键上。
  int get _leftCount {
    final total = _detail?.profile.songCount ?? 0;
    final left = total - _activeSongs.length;
    return left < 0 ? 0 : left;
  }

  /// 顶部 ⋯ 菜单 / 来源切换的跨平台换人。
  ///
  /// 换源失败**不能**把当前页清掉：用户已经在看这位歌手，换一个人找不到只能
  /// 说一句「那边没有」，页面保持原样。
  Future<void> _switchSource(MusicSearchSource target) async {
    final current = _detail;
    if (current == null || _switchingSource) return;
    if (current.profile.source == target) return;
    final artistName = current.profile.name;
    final switchGen = ++_switchGen;
    setState(() => _switchingSource = true);
    try {
      final detail = await _service.switchSource(artistName, target);
      await _waitUntilVisible();
      if (!mounted || switchGen != _switchGen) return;
      // 成功之后才作废旧代号：此时在跑的 _fillAlbums / 取色都属于上一位，
      // 该被丢掉；而失败时它们必须继续有效（见 [_switchGen] 的注释）。
      final gen = ++_loadGen;
      setState(() {
        _switchingSource = false;
        _detail = detail;
        _songsBySort
          ..clear()
          ..[ArtistSort.hot] = detail.songs;
        _moreDoneBySort
          ..clear()
          ..[ArtistSort.hot] = false;
        _songSort = ArtistSort.hot;
        _displayedSongSort = ArtistSort.hot;
        _songSortLoading = false;
        _songsExpanded = false;
        _albumSort = ArtistSort.hot;
        _manualSource = true;
        _moreBusy = false;
        _sortGen++;
        _albums = detail.albums;
        _displayedLatestAlbum = detail.albums.length > 1
            ? pickLatestRelease(detail.albums)
            : null;
        // 上一位的续接已被作废，它的 finally 不会再清这个标记：这里必须重置。
        _albumsFilling = false;
        _albumsDone = false;
        _similar = detail.similarArtists;
        _aboutExpanded = false;
      });
      showToast('已切换到 ${target.label}');
      // 换了一个人：整页底色、收藏态、专辑续接、相似艺人都要重新对齐。
      if (detail.profile.cover.isNotEmpty) {
        unawaited(_loadTintUrl(detail.profile.cover, gen));
      }
      unawaited(_loadFavorite(upgrade: true));
      unawaited(_fillAlbums(detail.profile, gen));
      if (detail.similarArtists.isEmpty &&
          detail.profile.source != MusicSearchSource.netease) {
        unawaited(_loadSimilarIfNeeded(detail.profile, gen));
      }
    } on ArtistUnavailable {
      await _waitUntilVisible();
      if (!mounted || switchGen != _switchGen) return;
      setState(() => _switchingSource = false);
      showToast('在${target.label}未找到「$artistName」');
    } catch (_) {
      await _waitUntilVisible();
      if (!mounted || switchGen != _switchGen) return;
      setState(() => _switchingSource = false);
      showToast('在${target.label}未找到「$artistName」');
    }
  }

  /// 音源平台选择表：当前平台打勾，点另一个原地换过去。
  Future<void> _openSourceSwitcher() async {
    final detail = _detail;
    if (detail == null || _switchingSource) return;
    HapticFeedback.selectionClick();
    final active = detail.profile.source;
    final picked = await showModalBottomSheet<MusicSearchSource>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      useRootNavigator: false,
      builder: (_) => _SourceSheet(
        active: active,
        busy: _switchingSource,
        artistName: detail.profile.name,
      ),
    );
    if (picked == null || !mounted || picked == active) return;
    await _switchSource(picked);
  }

  /// 全部专辑表（热度 / 时间排序 + 单曲 EP 筛选）：选中一张就把这张交回页面。
  Future<void> _openAllAlbumsSheet() async {
    if (_albums.isEmpty) return;
    HapticFeedback.selectionClick();
    final picked = await showModalBottomSheet<ArtistAlbum>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      isScrollControlled: true,
      useRootNavigator: false,
      builder: (_) => _AllAlbumsSheet(
        albums: _albums,
        fallbackCover: _detail?.profile.cover.isNotEmpty == true
            ? _detail!.profile.cover
            : widget.row.cover,
      ),
    );
    if (picked == null || !mounted) return;
    _openAlbum(picked);
  }

  void _openAlbum(ArtistAlbum album) {
    final platform = (_detail?.profile.source ?? widget.row.source).platform;
    if (platform == null || (album.id <= 0 && album.mid.isEmpty)) return;
    HapticFeedback.selectionClick();
    widget.onOpenPlaylist(
      MusicPlaylist(
        id: album.id,
        mid: album.mid,
        name: album.name,
        cover: album.cover,
        trackCount: album.trackCount,
        source: platform,
        kind: 'album',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    // 只认已裁决的那张：后台续接期间它保持不变，卡片不会反复换封面。
    final latestAlbum = _displayedLatestAlbum;
    final activeSongs = _activeSongs;
    // 曲目下面还有没有别的段落（专辑横排 / 相似艺人 / 简介）。
    //
    // 没有的话就不折到 8 首 —— 那种页面（只有一长串曲目）折起来等于让用户
    // 多点一次才能看到第 9 首，纯亏。表格类的大列表也因此仍是全量懒加载。
    final hasSectionsBelowSongs =
        _albums.length > 1 ||
        _similar.isNotEmpty ||
        (detail?.profile.desc.trim().isNotEmpty ?? false);
    final showPreview =
        hasSectionsBelowSongs &&
        !_songsExpanded &&
        activeSongs.length > _previewSongCount;
    final songRows = showPreview ? _previewSongCount : activeSongs.length;
    // 专辑横排：先摘掉「最新发布」那张，再按当前排序口径排。
    final shownLatest =
        latestAlbum ?? (_albums.length == 1 ? _albums.first : null);
    // 续页、换源都替换整个列表，其他状态变更可复用上次排序。
    final stripKey = (_albums, shownLatest, _albumSort);
    if (stripKey != _stripKey) {
      _stripKey = stripKey;
      _sortedStripAlbums = sortArtistAlbums(
        _albums.where((a) => !identical(a, shownLatest)).toList(growable: false),
        _albumSort,
      );
    }
    final stripAlbums = _sortedStripAlbums;
    final size = MediaQuery.sizeOf(context);
    // 大图高度：跟着宽度走（竖屏就是一整块近方图），但也别把矮屏幕整个吃掉。
    final heroHeight = math
        .min(size.width * 1.02, size.height * 0.54)
        .clamp(260.0, 440.0)
        .toDouble();
    final topInset = MediaQuery.paddingOf(context).top;
    // 整页都是取色底 + 全白字，所以把子树钉成深色：所有 Ios 控件自动走
    // 深色 token（白字、深色发丝线），不用给每一行单独传一遍颜色。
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
          builder: (context, animatedTint, child) {
            // 背景呼吸**停掉**：底栏现在是常驻液态玻璃，每帧改一次全屏底色
            // 会迫使底下那块玻璃 60/120fps 全速重抓背景（Issue #2）。这里改成
            // 一张静态色面 —— 采样到的歌手主色仍由外层 ColorTween 慢慢溶入，
            // 滚动时不再有任何整页重绘。
            Color breathe(double l) => TintFace(animatedTint ?? _tint).tone(l);
            return DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [breathe(0.48), breathe(0.36), breathe(0.26)],
                  stops: const [0.0, 0.55, 1.0],
                ),
              ),
              child: child,
            );
          },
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
                              coverUrl: artistArtworkUrl(widget.row.cover),
                              title: widget.row.title,
                              subtitle: widget.row.subtitle.isNotEmpty
                                  ? widget.row.subtitle
                                  : widget.row.source.label,
                              heroHeight: heroHeight,
                              topInset: topInset,
                              isArtist: true,
                            )
                    : RepaintBoundary(
                        child: CustomScrollView(
                        controller: _scroll,
                        // 预缓存视口外 500dp，惯性滚动进入新区域不闪空白帧。
                        scrollCacheExtent: ScrollCacheExtent.pixels(500),
                        // Apple 式惯性滚动。内容不足一屏时夹回起点，不让整页
                        // 被橡皮筋拖走（短歌单页里按钮/标题会跟着消失）。
                        physics: const _BoundedBouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        // Apple 式惯性滚动会冲得比 Clamping 更远；给一段缓存，
                        // 让刚划出视口的按钮/卡片保持挂载，回弹时不会闪一下。
                        slivers: [
                          SliverList.list(
                            children: [
                              _hero(detail.profile, heroHeight),
                              const SizedBox(height: 2),
                              _identity(
                                detail.profile,
                                heroHeight: heroHeight,
                                topInset: topInset,
                              ),
                              const SizedBox(height: 20),
                              _actions(detail),
                              const SizedBox(height: MeiloSkin.gapCard),

                              // 1. 最新发布 / 单专辑
                              if (_albums.isNotEmpty) ...[
                                if (_albums.length == 1) ...[
                                  IosSectionHeader('专辑'),
                                  _latestRelease(_albums.first),
                                ] else if (latestAlbum != null) ...[
                                  IosSectionHeader('最新发布'),
                                  // 换「最新发布」时只做一次 240ms 的柔和交叉淡入：
                                  // 新封面已经 precache 过，不会出现清空 → 暗底 → 淡入
                                  // 的三段闪烁（Issue #4）。
                                  AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 240),
                                    switchInCurve: Curves.easeOut,
                                    switchOutCurve: Curves.easeIn,
                                    child: KeyedSubtree(
                                      key: ValueKey<String>(
                                        'artist-latest-'
                                        '${latestAlbum.mid.isNotEmpty ? latestAlbum.mid : latestAlbum.id}'
                                        '|${latestAlbum.name}',
                                      ),
                                      child: _latestRelease(latestAlbum),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: MeiloSkin.gapCard),
                              ],

                              // 2. 热门 / 最新歌曲（标题行右边挂分段胶囊）
                              _songsHeader(activeSongs),
                              if (activeSongs.isEmpty && !_songSortLoading)
                                const Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: MeiloSkin.pagePad,
                                  ),
                                  child: IosFooterText('暂无曲目'),
                                ),
                            ],
                          ),
                          if (activeSongs.isNotEmpty) ...[
                            // Apple 的 Top Songs 就是直接坐在色面上：没有卡片底，
                            // 只有行与行之间一根很淡的线。给卡填 6% 白会得到一圈
                            // 看得见的矩形边，反而像贴了张纸。
                            // 切换排序时旧列表原地柔和压暗，新桶回来再原子替换；
                            // 空态与专辑区块都不会先闪一下（问题 #12）。
                            SliverAnimatedOpacity(
                              duration: const Duration(milliseconds: 160),
                              curve: Curves.easeOut,
                              opacity: _songSortLoading ? 0.55 : 1.0,
                              sliver: IosGroupedSliver(
                                dark: true,
                                color: Colors.transparent,
                                dividerColor: Colors.white.withValues(
                                  alpha: 0.10,
                                ),
                                itemCount: songRows,
                                itemBuilder: (context, index) =>
                                    _songRow(true, activeSongs[index]),
                              ),
                            ),
                            if (showPreview)
                              SliverToBoxAdapter(
                                child: _expandSongsRow(detail.profile),
                              ),
                            if (!showPreview &&
                                !(_moreDoneBySort[_displayedSongSort] ??
                                    false) &&
                                (_leftCount > 0 ||
                                    (detail.profile.songCount == 0 &&
                                        activeSongs.length >= 20)))
                              SliverToBoxAdapter(
                                child: _moreRow(true, detail.profile),
                              ),
                          ],

                          // 3. 专辑横排（排除最新发布那张）
                          if (_albums.length > 1) ...[
                            SliverToBoxAdapter(child: _albumsHeader()),
                            SliverToBoxAdapter(child: _albumStrip(stripAlbums)),
                          ],

                          // 4. 相似艺人（Apple Music：在关于之前）
                          if (_similar.isNotEmpty)
                            SliverToBoxAdapter(
                              child: _similarArtists(_similar),
                            ),

                          // 5. 关于歌手
                          if (detail.profile.desc.trim().isNotEmpty)
                            SliverToBoxAdapter(
                              child: _aboutSection(detail.profile),
                            ),

                          // 底栏高度运行时实测：订阅后迷你条出现/消失时
                          // 留白立刻跟上。
                          ListenableBuilder(
                            listenable: widget.state.structuralChanges,
                            builder: (context, _) => SliverToBoxAdapter(
                              key: const ValueKey<String>(
                                'artist-bottom-spacer',
                              ),
                              child: SizedBox(
                                // 常驻底栏（问题 #7）：最后一行必须完整停在
                                // 迷你条 + Dock 上方，按 Shell 实测高度留白。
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
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: GlassBackdropGroup(
                  child: _topBar(
                    heroHeight: heroHeight,
                    topInset: topInset,
                    title: detail?.profile.name ?? widget.row.title,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 顶部栏压在整页之上：静止时只留玻璃圆钮，滚过大图后共用详情页的
  /// 柔边底衬与居中标题；按钮统一走 [IosGlassPillButton]。
  Widget _topBar({
    required double heroHeight,
    required double topInset,
    required String title,
  }) {
    final collapseStart =
        (heroHeight - topInset - IosKit.toolbarContent).clamp(
          40.0,
          double.infinity,
        ).toDouble();
    return DetailScrollTopBar(
      scrollOffset: _offset,
      topInset: topInset,
      title: title,
      titleKey: const ValueKey('artist-topbar-title'),
      backdropKey: const ValueKey('artist-topbar-backdrop'),
      tintFace: TintFace(_tint),
      collapseStart: collapseStart,
      collapseEnd: (collapseStart + 48)
          .clamp(88.0, double.infinity)
          .toDouble(),
      leading: SizedBox(
        width: 44,
        height: 44,
        child: Center(
          child: IosGlassPillButton(
            onTap: widget.onClose,
            semanticLabel: '返回',
            dark: true,
            width: 38,
            height: 38,
            child: const KeyedSubtree(
              key: ValueKey('artist-back'),
              child: Icon(
                AppIcons.playlistBack,
                size: MeiloSkin.fabIcon,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
      trailing: <Widget>[
        SizedBox(
          width: 44,
          height: 44,
          child: Center(child: _topBarFavorite()),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 44,
          height: 44,
          child: Center(child: _topBarMore()),
        ),
      ],
    );
  }

  /// 整页大图：进场推近 → 停住后极慢呼吸 → 随滚动继续放大（视差）。
  /// 名字不压在图上 —— 图只负责画面，文字落在下方的取色面上。
  Widget _hero(ArtistProfile p, double height) {
    final rawUrl = p.cover.isNotEmpty ? p.cover : widget.row.cover;
    final url = artistArtworkUrl(rawUrl);
    // 下缘淡成透明，让页面那层取色渐变自己从底下透上来。不再预先烘一个
    // 固定颜色去「接」，就永远不会有接缝 —— 之前那条亮横线正是烘出来的
    // 硬烘一个颜色与页面渐变在该高度上的实际值不一致时留下的边。
    final fadeStart = (1 - 150 / height).clamp(0.0, 0.98);
    return SizedBox(
      height: height,
      child: ClipRect(
        child: ShaderMask(
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: const [Colors.white, Colors.white, Color(0x00FFFFFF)],
            stops: [0.0, fadeStart, 1.0],
          ).createShader(rect),
          blendMode: BlendMode.dstIn,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ValueListenableBuilder<double>(
                valueListenable: _offset,
                child: url.isEmpty
                    ? _artworkFallback(p.name)
                    : CoverArt(
                        url: url,
                        expand: true,
                        radius: 0,
                        decodeSize: 760,
                        placeholderColor: _tone(0.38),
                      ),
                builder: (context, off, artwork) {
                  final t = (off / height).clamp(0.0, 1.0);
                  return AnimatedBuilder(
                    animation: _heroMotion,
                    child: artwork,
                    builder: (context, artwork) {
                      final reduced =
                          Motion.reduced(context) ||
                          (SkinScope.maybeOf(context)?.animatedArt ?? true) ==
                              false;
                      final enter = reduced
                          ? 1.0
                          : Motion.enter.transform(
                              _enter.value.clamp(0.0, 1.0),
                            );
                      final drift = reduced
                          ? 0.0
                          : math.sin(_drift.value * math.pi * 2) * 0.018;
                      // 横移 5.5% 图宽的极慢漂移（42s 一来回）；滚动时再往
                      // 上让 10dp，给视差一点「图比文字走得慢」的纵深。
                      final pan = reduced ? 0.0 : (_pan.value - 0.5) * 0.055;
                      // 下拉过拽（off < 0）时像 Apple Music 那样把头像往上拉长：
                      // 复用详情页共享的橡皮筋曲线，减弱动态效果时不拉伸。
                      final overscroll = reduced || off >= 0
                          ? 1.0
                          : detailCoverOverscrollScale(off);
                      final scale =
                          ((1.16 - 0.16 * enter + drift + t * 0.26) *
                                  overscroll)
                              .clamp(1.0, 1.6);
                      return Opacity(
                        opacity: (0.25 + 0.75 * enter).clamp(0.0, 1.0),
                        child: Transform.translate(
                          offset: Offset(pan * height * 0.5, -t * 10),
                          child: Transform.scale(
                            scale: scale,
                            alignment: Alignment.bottomCenter,
                            child: artwork,
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
              // 顶部压暗：状态栏与返回键压在亮封面上也读得清。
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.38),
                        Colors.black.withValues(alpha: 0.08),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.32, 0.60],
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

  /// 没有头像时的底图：强调色斜向渐变 + 名字首字。
  Widget _artworkFallback(String name) {
    // State.context 在强制深色 Theme 之上，浅色模式下取色会得到深色模式
    // 强调色的反面（纯黑）——这里用 Builder 拿强制深色子树里的 context。
    return Builder(
      builder: (context) {
        final accent = iosAccent(context);
        final initial = name.isEmpty
            ? '♪'
            : String.fromCharCode(name.runes.first);
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(accent, Colors.black, 0.18)!,
                accent.withValues(alpha: 0.55),
                _tone(0.30),
              ],
            ),
          ),
          child: Center(
            child: Text(
              initial,
              style: MeiloType.style(
                size: 132,
                weight: FontWeight.w700,
                color: Colors.white.withValues(alpha: 0.26),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 名字块：Apple 把名字放在图**下方**的取色面上 —— 大字白名 + 简洁档案行。
  /// 压在图上会跟封面抢，图也被迫压暗一大块，反而不像 Apple。
  Widget _identity(
    ArtistProfile p, {
    required double heroHeight,
    required double topInset,
  }) {
    final tracking = iosTracking(context);
    final collapseStart =
        (heroHeight - topInset - IosKit.toolbarContent).clamp(
          40.0,
          double.infinity,
        ).toDouble();
    final collapseEnd = (collapseStart + 48)
        .clamp(88.0, double.infinity)
        .toDouble();
    final facts = <String>[
      if (p.aliases.isNotEmpty) p.aliases,
      p.source.label,
      if (p.songCount > 0) '${p.songCount} 首歌曲',
      if (p.albumCount > 0) '${p.albumCount} 张专辑',
    ].join(' · ');
    return Transform.translate(
      offset: const Offset(0, -6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ValueListenableBuilder<double>(
              valueListenable: _offset,
              builder: (context, off, _) {
                final collapse = detailTopBarCollapseProgress(
                  off,
                  start: collapseStart,
                  end: collapseEnd,
                );
                return AnimatedBuilder(
                  animation: _enter,
                  builder: (context, child) {
                    final reduced = Motion.reduced(context);
                    final t = reduced
                        ? 1.0
                        : Motion.enter.transform(
                            _enter.value.clamp(0.0, 1.0),
                          );
                    final enterOpacity = t.clamp(0.0, 1.0).toDouble();
                    return Opacity(
                      // 顶栏标题出现时这枚大名字必须已经让位，不然两处同时亮。
                      opacity: math
                          .min(enterOpacity, 1.0 - collapse)
                          .clamp(0.0, 1.0)
                          .toDouble(),
                      child: Transform.translate(
                        offset: Offset(0, (1 - t) * 14),
                        child: child,
                      ),
                    );
                  },
                  child: Text(
                    p.name,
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
                );
              },
            ),
            if (facts.isNotEmpty) ...[
              const SizedBox(height: 2),
              // 档案行本身就是换源入口（点一下弹平台表）。文案一个字不改：
              // 它是这一页的「身份指纹」，只把行本身换成液态玻璃胶囊。
              Pressable(
                key: const ValueKey('artist-source-switcher'),
                onTap: () => unawaited(_openSourceSwitcher()),
                builder: (context, pressed) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(
                      alpha: pressed ? 0.20 : 0.14,
                    ),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.20),
                      width: 0.5,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          facts,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MeiloType.footnote(tracking).copyWith(
                            color: Colors.white.withValues(
                              alpha: pressed ? 0.95 : 0.80,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        AppIcons.chevronDown,
                        size: 13,
                        color: Colors.white.withValues(alpha: 0.65),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            // 自动兜底匹配到的平台：说清楚「你在看的是另一个源上的同一个人」，
            // 顺手把「点按切回原平台」这条出路指出来 —— 一句写着「点按切换平台」
            // 却点不动的说明文字，比不说更糟。
            if (_autoMatchedSource)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Semantics(
                  button: true,
                  label: '切换平台',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unawaited(_openSourceSwitcher()),
                    child: Text(
                      '已自动匹配 ${p.source.label} · 点按切换平台',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeiloType.caption1(tracking)
                          .copyWith(color: Colors.white.withValues(alpha: 0.46)),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 当前这份详情是「兜底匹配」来的（详情平台 ≠ 点进来时的行平台），
  /// 且用户还没手动切过 —— 才值得提示一句。
  bool get _autoMatchedSource {
    final p = _detail?.profile;
    if (p == null || _manualSource) return false;
    return p.source != widget.row.source;
  }

  /// 顶栏右上角的收藏歌手玻璃圆（与专辑页 / 歌单页同一手感）。
  Widget _topBarFavorite() {
    return IosGlassPillButton(
      onTap: _toggleFavorite,
      semanticLabel: _favorite ? '已收藏' : '收藏歌手',
      dark: true,
      width: 38,
      height: 38,
      child: KeyedSubtree(
        key: const ValueKey('artist-favorite'),
        child: Icon(
          _favorite ? AppIcons.heartFilled : AppIcons.heartOutline,
          size: 20,
          color: _favorite ? MeiloSkin.appleMusicRedDark : Colors.white,
        ),
      ),
    );
  }

  /// 顶栏右上角的 ⋯ 玻璃圆：与收藏圆同形同料，隔 8dp 并排。
  ///
  /// 页面级动作（换平台 / 搜这位歌手 / 下载整列 / 收藏）都收进这一颗菜单，
  /// 顶栏就不用再排第三第四个圈。
  Widget _topBarMore() {
    // 详情还没到时菜单里的每一项都无从谈起：视觉置灰并禁用点击，而不是
    // 看起来能点、点下去静默无响应（问题 #13）。
    final enabled = _detail != null && !_switchingSource;
    return Semantics(
      button: true,
      enabled: enabled,
      label: '更多操作',
      child: Builder(
        builder: (anchor) => IosGlassPillButton(
          onTap: enabled ? () => _openArtistMenu(anchor) : null,
          dark: true,
          width: 38,
          height: 38,
          child: KeyedSubtree(
            key: const ValueKey('artist-more'),
            child: Icon(
              AppIcons.more,
              size: 20,
              color: Colors.white.withValues(alpha: enabled ? 1 : 0.35),
            ),
          ),
        ),
      ),
    );
  }

  /// 页面级 ⋯ 菜单：对齐 Apple Music 歌手页（问题 #13）。
  ///
  /// 收藏/取消收藏**不在这里** —— 顶栏左侧那颗爱心已经是同一件事，菜单里
  /// 再放一次只会让两个入口互相打脸。
  Future<void> _openArtistMenu(BuildContext anchor) async {
    final detail = _detail;
    if (detail == null || _switchingSource) return;
    final RenderBox? box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final Rect anchorRect = box.localToGlobal(Offset.zero) & box.size;
    final profile = detail.profile;
    final songs = _activeSongs;
    final cover = profile.cover.isNotEmpty ? profile.cover : widget.row.cover;
    final pinned = await LibraryPinsStore.isPinned(_entry.key);
    if (!mounted || _switchingSource) return;
    await showIosContextMenu(
      context: context,
      dark: true,
      anchorRect: anchorRect,
      surfaceTint: _tint,
      preview: IosContextPreviewCard(
        dark: true,
        coverUrl: cover,
        title: profile.name,
        subtitle: [
          profile.source.label,
          if (profile.songCount > 0) '${profile.songCount} 首歌曲',
        ].join(' · '),
        surfaceTint: _tint,
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: pinned ? '取消置顶' : '置顶到音乐库',
          icon: pinned ? AppIcons.pinFilled : AppIcons.pin,
          onTap: () => unawaited(_togglePin()),
        ),
        IosContextAction(
          label: '分享歌手',
          icon: AppIcons.share,
          onTap: () => unawaited(_shareArtist(profile)),
        ),
        IosContextAction(
          label: '播放热门歌曲',
          icon: AppIcons.play,
          onTap: () => unawaited(_playHotSongs()),
        ),
        IosContextAction(
          label: '切换音源平台（当前：${profile.source.label}）',
          icon: AppIcons.tune,
          onTap: () => unawaited(_openSourceSwitcher()),
        ),
        if (widget.onDownloadAll != null && songs.isNotEmpty)
          IosContextAction(
            label: '下载当前列表曲目',
            icon: AppIcons.download,
            onTap: () => unawaited(_downloadSongs(songs)),
          ),
        IosContextAction(
          label: '刷新资料',
          icon: AppIcons.refresh,
          onTap: () {
            if (_switchingSource) return;
            unawaited(_load());
          },
        ),
      ],
    );
  }

  /// 置顶 / 取消置顶这位歌手（首页「已置顶」区）。
  Future<void> _togglePin() async {
    final PinToggle result;
    try {
      result = await LibraryPinsStore.toggle(LibraryPin.ofEntry(_entry));
    } catch (_) {
      if (mounted) showToast('置顶没存下来，再试一次');
      return;
    }
    if (!mounted) return;
    switch (result) {
      case PinToggle.pinned:
        HapticFeedback.selectionClick();
        showToast('已置顶到音乐库');
      case PinToggle.unpinned:
        HapticFeedback.selectionClick();
        showToast('已取消置顶');
      case PinToggle.limitReached:
        showToast('最多置顶 ${LibraryPinsStore.maxPins} 项');
      case PinToggle.invalid:
        break;
    }
  }

  /// 分享歌手：把名字、平台与主页信息复制到剪贴板（本机没有系统分享面板的
  /// 统一入口，复制 + Toast 是 Apple Music 之外最稳的等价物）。
  Future<void> _shareArtist(ArtistProfile profile) async {
    final aliases = profile.aliases.trim();
    final text = <String>[
      profile.name,
      if (aliases.isNotEmpty) aliases,
      profile.source.label,
      if (profile.songCount > 0) '${profile.songCount} 首歌曲',
    ].join(' · ');
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showToast('已复制歌手信息');
  }

  /// 播放热门歌曲：不管当前屏上排的是热门还是发布时间，都取热门桶整份入队。
  Future<void> _playHotSongs() async {
    if (_busy) return;
    final songs = _songsBySort[ArtistSort.hot] ?? _activeSongs;
    if (songs.isEmpty) {
      showToast('这位歌手还没有可播放的曲目');
      return;
    }
    setState(() => _busy = true);
    try {
      final books = [for (final s in songs) musicBook(s)];
      widget.state.adoptMany(books);
      widget.state.queue.setList(
        [for (final b in books) QueueItem(b.id, 1)],
        startAt: 0,
        shuffle: false,
      );
      await widget.onOpenBook(books.first.id);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Apple Music 双等宽胶囊：播放 / 随机播放。收藏已移入顶栏右上角玻璃圆钮。
  Widget _actions(ArtistDetail detail) {
    final songs = _activeSongs;
    final enabled = songs.isNotEmpty;
    return DetailPlayShuffleBar(
      playKey: const ValueKey('artist-play'),
      shuffleKey: const ValueKey('artist-shuffle'),
      onPlay: enabled ? () => _play(songs.first) : null,
      onShuffle: enabled ? _playShuffled : null,
    );
  }

  /// 歌曲段标题行：左边标题，右边「热门 / 发布时间」分段胶囊。
  Widget _songsHeader(List<MusicSong> songs) {
    final tracking = iosTracking(context);
    final title = songs.isEmpty
        ? '歌曲'
        : (_displayedSongSort == ArtistSort.hot ? '热门歌曲' : '最新歌曲');
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        MeiloSkin.pagePad,
        6,
        MeiloSkin.pagePad,
        10,
      ),
      child: Row(
        children: <Widget>[
          Text(
            title,
            style: MeiloType.title3(tracking)
                .copyWith(fontWeight: FontWeight.w700, color: Colors.white),
          ),
          const Spacer(),
          if (_songSortLoading)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: SizedBox(
                width: 14,
                height: 14,
                child: CupertinoActivityIndicator(
                  radius: 7,
                  color: Colors.white.withValues(alpha: 0.6),
                ),
              ),
            ),
          _SortPill(
            hotKey: const ValueKey('artist-song-sort-hot'),
            latestKey: const ValueKey('artist-song-sort-latest'),
            sort: _songSort,
            onChanged: (next) => unawaited(_setSongSort(next)),
          ),
        ],
      ),
    );
  }

  /// 「查看全部歌曲」：8 首预览下面那条半透明行键。
  Widget _expandSongsRow(ArtistProfile profile) {
    final tracking = iosTracking(context);
    final total = math.max(_activeSongs.length, profile.songCount);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        MeiloSkin.pagePad,
        8,
        MeiloSkin.pagePad,
        0,
      ),
      child: AppleCardPressable(
        key: const ValueKey('artist-songs-expand'),
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _songsExpanded = true);
        },
        pressedScale: 0.97,
        borderRadius: 999,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.11),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            children: <Widget>[
              Text(
                '查看全部歌曲',
                style: MeiloType.footnote(tracking)
                    .copyWith(color: Colors.white, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text(
                '共 $total 首',
                style: MeiloType.withTabular(
                  MeiloType.caption1(tracking)
                      .copyWith(color: Colors.white.withValues(alpha: 0.62)),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                AppIcons.chevronRight,
                size: 16,
                color: Colors.white.withValues(alpha: 0.55),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 专辑段标题行：左边「专辑」，右边排序胶囊（+ 专辑多时的「全部」入口）。
  Widget _albumsHeader() {
    final tracking = iosTracking(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        MeiloSkin.pagePad,
        MeiloSkin.gapCard,
        MeiloSkin.pagePad,
        10,
      ),
      child: Row(
        children: <Widget>[
          Text(
            '专辑',
            style: MeiloType.title3(tracking)
                .copyWith(fontWeight: FontWeight.w700, color: Colors.white),
          ),
          const Spacer(),
          if (_albums.length > 6) ...[
            Pressable(
              key: const ValueKey('artist-albums-all'),
              onTap: () => unawaited(_openAllAlbumsSheet()),
              builder: (context, pressed) => Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  '全部',
                  style: MeiloType.caption1(tracking).copyWith(
                    color: Colors.white.withValues(alpha: pressed ? 1.0 : 0.70),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
          _SortPill(
            hotKey: const ValueKey('artist-album-sort-hot'),
            latestKey: const ValueKey('artist-album-sort-latest'),
            sort: _albumSort,
            onChanged: (next) {
              if (next == _albumSort) return;
              HapticFeedback.selectionClick();
              setState(() => _albumSort = next);
            },
          ),
        ],
      ),
    );
  }

  /// 「最新发布」：左 84×84 圆角封面 + 右日期 / 专辑名 / 首数。
  /// 点击走和专辑横排同一条 [onOpenPlaylist] 链路。
  Widget _latestRelease(ArtistAlbum album) {
    const dark = true;
    final tracking = iosTracking(context);
    return Padding(
      key: const ValueKey('artist-latest-release'),
      padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
      child: AppleCardPressable(
        onTap: () => _openAlbum(album),
        pressedScale: 0.96,
        borderRadius: IosKit.cardRadius,
        child: Container(
          // 固定最小高：标题 1 行 / 2 行切换时卡片高度不变，下方热门歌曲
          // 不会跟着上下跳（Issue #4）。
          constraints: const BoxConstraints(minHeight: 88),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(IosKit.cardRadius),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          child: Row(
            children: [
              CoverArt(
                url: album.cover.isNotEmpty
                    ? album.cover
                    : (_detail?.profile.cover.isNotEmpty == true
                          ? _detail!.profile.cover
                          : widget.row.cover),
                size: 84,
                radius: 10,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (album.date.isNotEmpty)
                      Text(
                        album.date,
                        style: MeiloType.caption1(tracking)
                            .copyWith(color: MeiloSkin.faint(dark)),
                      ),
                    const SizedBox(height: 4),
                    // 固定至少 2 行的位置：短标题也占住这块高，长标题截断在
                    // 第二行；1 行 / 2 行切换时卡片总高不变。
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          album.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MeiloType.style(
                            size: 17,
                            weight: FontWeight.w600,
                            color: MeiloSkin.text(dark),
                          ),
                        ),
                      ),
                    ),
                    if (album.trackCount > 0) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${album.trackCount} 首',
                        style: MeiloType.withTabular(
                          MeiloType.caption1(tracking)
                              .copyWith(color: MeiloSkin.faint(dark)),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 歌手简介：Apple Music 风格的半透明圆角卡，放在「相似艺人」之后。
  /// 3 行折叠 / 展开，按钮文案统一为「展开」/「收起」。
  Widget _aboutSection(ArtistProfile profile) {
    final tracking = iosTracking(context);
    final style = MeiloType.footnote(tracking)
        .copyWith(color: Colors.white.withValues(alpha: 0.78), height: 1.5);
    return Padding(
      key: const ValueKey('artist-about-section'),
      padding: const EdgeInsets.fromLTRB(
        MeiloSkin.pagePad,
        MeiloSkin.gapCard,
        MeiloSkin.pagePad,
        0,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final painter = TextPainter(
            text: TextSpan(text: profile.desc, style: style),
            maxLines: 3,
            textDirection: TextDirection.ltr,
            // 裸 TextPainter 不跟随系统大字号：Text 已放大 3 行装不下，
            // 这里却仍按原始字号判定未截断，「展开」按钮就不显示了。
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: box.maxWidth - 28);
          final overflows = painter.didExceedMaxLines;
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '关于 ${profile.name}',
                  style: MeiloType.style(
                    size: 17,
                    weight: FontWeight.w600,
                    color: Colors.white,
                    tracking: tracking,
                  ),
                ),
                const SizedBox(height: 8),
                AnimatedSize(
                  duration: Motion.of(
                    context,
                    const Duration(milliseconds: 220),
                  ),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topLeft,
                  child: Text(
                    profile.desc,
                    maxLines: _aboutExpanded || !overflows ? null : 3,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
                if (overflows) ...<Widget>[
                  const SizedBox(height: 4),
                  Pressable(
                    key: const ValueKey('artist-about-toggle'),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _aboutExpanded = !_aboutExpanded);
                    },
                    builder: (context, pressed) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        _aboutExpanded ? '收起' : '展开',
                        style: MeiloType.footnote(tracking).copyWith(
                          color: Colors.white.withValues(
                            alpha: pressed ? 1.0 : 0.62,
                          ),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  /// 「相似艺人」：88dp 圆形头像 + 居中姓名，横排可滑。
  Widget _similarArtists(List<SimilarArtist> artists) {
    const dark = true;
    final tracking = iosTracking(context);
    return Column(
      key: const ValueKey('artist-similar-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: MeiloSkin.gapCard),
        IosSectionHeader('相似艺人'),
        SnapRow(
          height: 128,
          step: 88 + 16,
          padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
          spacing: 16,
          itemCount: artists.length,
          itemBuilder: (context, i) {
            final a = artists[i];
            return AppleCardPressable(
              key: ValueKey<String>('artist-similar-${a.source}-${a.id}'),
              onTap: widget.onOpenArtist == null
                  ? null
                  : () => widget.onOpenArtist!(
                      MusicSearchRow(
                        kind: MusicSearchKind.artist,
                        source:
                            MusicSearchSource.tryOfId(a.source) ??
                            MusicSearchSource.netease,
                        id: a.id,
                        title: a.name,
                        subtitle: '',
                        cover: a.cover,
                      ),
                    ),
              pressedScale: 0.96,
              borderRadius: 12,
              child: SizedBox(
                width: 88,
                child: Column(
                  children: [
                    // 88dp 圆形头像，网易云图床 403 时自动回落占位。
                    a.cover.isEmpty
                        ? Container(
                            width: 88,
                            height: 88,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: MeiloSkin.placeholder(dark),
                            ),
                            child: Icon(
                              AppIcons.account,
                              size: 36,
                              color: MeiloSkin.faint(dark),
                            ),
                          )
                        : CoverArt(url: a.cover, size: 88, radius: 44),
                    const SizedBox(height: 8),
                    Text(
                      a.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: MeiloType.footnote(tracking).copyWith(
                        color: MeiloSkin.text(dark),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _albumStrip(List<ArtistAlbum> albums) {
    // 页面的 State context 在 Theme 之外，iosIsDark 读到的是外层浅色；
    // 这一页永远是深色底，所以直接钉死。
    const dark = true;
    final tracking = iosTracking(context);
    // 高度按系统字号现算：封面 118 + 8 间距 + 两行标题(36) + 2 + 副标(16) + 6。
    // 写死 184 时 1.3× 字号下第二行会被裁掉（RenderFlex overflow）。
    final ts = MediaQuery.textScalerOf(context);
    final stripHeight = 118 + 8 + ts.scale(36) + 2 + ts.scale(16) + 6;
    return SnapRow(
      height: stripHeight,
      step: 118 + 12,
      padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
      spacing: 12,
      itemCount: albums.length,
      itemBuilder: (context, i) {
        final a = albums[i];
        return AppleCardPressable(
          onTap: () => _openAlbum(a),
          pressedScale: 0.96,
          borderRadius: 12,
          child: SizedBox(
            width: 118,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CoverArt(
                  url: a.cover.isNotEmpty
                      ? a.cover
                      : (_detail?.profile.cover.isNotEmpty == true
                            ? _detail!.profile.cover
                            : widget.row.cover),
                  size: 118,
                  radius: 12,
                ),
                const SizedBox(height: 8),
                Text(
                  a.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.footnote(tracking).copyWith(
                    color: MeiloSkin.text(dark),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (a.date.isNotEmpty) a.date,
                    if (a.trackCount > 0) '${a.trackCount} 首',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.caption1(tracking)
                      .copyWith(color: MeiloSkin.faint(dark)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 「加载更多」那一行：右边写还剩多少首，取的时候换成转圈。
  Widget _moreRow(bool dark, ArtistProfile profile) {
    final tracking = iosTracking(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: IosGroupedCard(
        dark: true,
        color: Colors.transparent,
        children: [
          IosListRow(
            title: _moreBusy ? '正在取…' : '加载更多',
            // 深色取色底上用白色系：外层 State.context 的 iosAccent 在浅色模式
            // 下会取到纯黑，画在这块深色卡片上根本看不清。
            titleColor: Colors.white.withValues(alpha: 0.85),
            trailing: _moreBusy
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CupertinoActivityIndicator(
                      radius: 8,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  )
                : Text(
                    _leftCount > 0 ? '还剩 $_leftCount 首' : '查看下一页',
                    style: MeiloType.caption1(tracking)
                        .copyWith(color: MeiloSkin.faint(dark)),
                  ),
            onTap: _moreBusy ? null : _loadMore,
          ),
        ],
      ),
    );
  }

  Widget _songRow(bool dark, MusicSong song) {
    // 曲目行只读结构字段（当前曲 / 播放状态 / 收藏），不读 position，
    // 避免随播放进度上报频繁重建整张歌手曲目列表。
    return ListenableBuilder(
      listenable: widget.state.structuralChanges,
      builder: (context, _) => _songRowContent(dark, song),
    );
  }

  Widget _songRowContent(bool dark, MusicSong song) {
    final tracking = iosTracking(context);
    // 用 playRid / 名称兜底，避免 id==0 的多首歌撞同一个 ValueKey 崩溃。
    final rowKeyId = song.id != 0
        ? '${song.id}'
        : (song.playRid.isNotEmpty
              ? song.playRid
              : '${song.name}|${song.artist}');
    final fallbackCover = _detail?.profile.cover.isNotEmpty == true
        ? _detail!.profile.cover
        : widget.row.cover;
    final book = musicBook(song);
    final active = isActiveMusicTrack(widget.state, song: song);
    // 长按菜单必须锚在这一行上，而不是整页 State.context —— 后者会让菜单
    // 飘到屏幕中部。Builder 提供当前行的 BuildContext 给一路两种入口共用。
    return Builder(
      builder: (rowContext) => AppleSwipeTrackRow(
        key: ValueKey<String>('artist-swipe-row-$rowKeyId'),
        onPlayNext: () => _queueSong(song, next: true),
        onPlayLast: () => _queueSong(song, next: false),
        isFavorite: widget.state.isFaved(book.id),
        onToggleFavorite: () => _toggleSongFavorite(song, book),
        child: IosListRow(
          leading: PlayingCoverOverlay(
            isActive: active,
            playing: widget.state.playing,
            borderRadius: MeiloSkin.radiusRowCover,
            child: CoverArt(
              url: song.cover.isNotEmpty ? song.cover : fallbackCover,
              size: 44,
              radius: MeiloSkin.radiusRowCover,
            ),
          ),
          title: song.name,
          // 深色取色底上正在播放行标题统一白色 + 粗体，不依赖 accent。
          titleColor: active ? Colors.white : null,
          titleWeight: active ? FontWeight.w700 : null,
          subtitle: song.subtitleCompact.isEmpty ? null : song.subtitleCompact,
          subtitleMaxLines: 1,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                song.lengthLabel,
                style: MeiloType.withTabular(
                  MeiloType.caption1(tracking)
                      .copyWith(color: MeiloSkin.faint(dark)),
                ),
              ),
              Builder(builder: (ctx) => _songMenuButton(ctx, song, rowKeyId)),
            ],
          ),
          onTap: () => _play(song),
          onLongPress: () => _showSongContextMenu(rowContext, song),
        ),
      ),
    );
  }

  /// 行尾那颗 ⋯：Apple 曲目行的右侧按钮，点开与长按同一组动作。
  Widget _songMenuButton(BuildContext anchor, MusicSong song, String rowKeyId) {
    return Pressable(
      key: ValueKey<String>('artist-song-menu-$rowKeyId'),
      onTap: () => _showSongContextMenu(anchor, song),
      builder: (context, pressed) => SizedBox(
        width: 40,
        height: 40,
        child: Center(
          child: Icon(
            AppIcons.more,
            size: 20,
            color: Colors.white.withValues(alpha: pressed ? 1.0 : 0.55),
          ),
        ),
      ),
    );
  }

  /// 单曲分享：打开海报抽屉。
  Future<void> _shareSong(MusicSong song) {
    final fallback = _detail?.profile.cover.isNotEmpty == true
        ? _detail!.profile.cover
        : widget.row.cover;
    return showSongShareSheet(
      context: context,
      title: song.name,
      artist: song.artist,
      coverUrl: song.cover.isNotEmpty ? song.cover : fallback,
      rid: song.rid.isNotEmpty ? song.rid : song.playRid,
      qualityLabel: song.quality,
      platformLabel: song.source.label,
      palette: null,
      dark: true,
    );
  }

  /// 歌手页曲目行的 iOS 上下文菜单：下一首播放 / 加入队列 / 收藏或取消收藏 /
  /// 添加到歌单。与专辑页 / 歌单页保持同一套动作口径。
  Future<void> _showSongContextMenu(BuildContext anchor, MusicSong song) async {
    final RenderBox? box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final Rect anchorRect = box.localToGlobal(Offset.zero) & box.size;
    final book = musicBook(song);
    final faved = widget.state.isFaved(book.id);

    await showIosContextMenu(
      context: context,
      dark: true,
      anchorRect: anchorRect,
      surfaceTint: _tint,
      preview: IosContextPreviewCard(
        dark: true,
        coverUrl: song.cover.isNotEmpty
            ? song.cover
            : (_detail?.profile.cover.isNotEmpty == true
                  ? _detail!.profile.cover
                  : widget.row.cover),
        title: song.name,
        subtitle: song.subtitleCompact.isEmpty ? null : song.subtitleCompact,
        surfaceTint: _tint,
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: '下一首播放',
          icon: AppIcons.play,
          onTap: () => _queueSong(song, next: true),
        ),
        IosContextAction(
          label: '加入播放队列',
          icon: AppIcons.queue,
          onTap: () => _queueSong(song, next: false),
        ),
        IosContextAction(
          label: faved ? '取消收藏' : '收藏',
          icon: faved ? AppIcons.heartFilled : AppIcons.heartOutline,
          onTap: () => _toggleSongFavorite(song, book),
        ),
        IosContextAction(
          label: '添加到歌单',
          icon: AppIcons.playlistAdd,
          onTap: () => showAddToPlaylistSheet(context: context, song: song),
        ),
        IosContextAction(
          label: '分享歌曲',
          icon: AppIcons.share,
          onTap: () => unawaited(_shareSong(song)),
        ),
        if (widget.onDownloadAll != null)
          IosContextAction(
            label: '下载这首歌',
            icon: AppIcons.download,
            onTap: () => unawaited(_downloadSongs(<MusicSong>[song])),
          ),
        if (widget.onSearchSong != null)
          IosContextAction(
            label: '搜其他音源',
            icon: AppIcons.search,
            onTap: () =>
                widget.onSearchSong!('${song.name} ${song.artist}'.trim()),
          ),
      ],
    );
  }

  /// 下载当前列表 / 单曲：入队后给一句确认。
  ///
  /// 宿主那条回调只负责把任务排进下载队列，界面上什么都不会变；没有这句
  /// Toast，用户点完「下载」看不到任何反馈，会以为没点中。
  Future<void> _downloadSongs(List<MusicSong> songs) async {
    final run = widget.onDownloadAll;
    if (run == null || songs.isEmpty) return;
    HapticFeedback.selectionClick();
    await run(songs);
    if (mounted) showToast('已加入下载队列 · ${songs.length} 首');
  }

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

  void _toggleSongFavorite(MusicSong song, BookAudio book) {
    widget.state.adoptMany(<BookAudio>[book]);
    widget.state.toggleFavOf(book.id);
    final fav = widget.state.isFaved(book.id);
    showToast(fav ? '已收藏 · ${song.name}' : '已取消收藏 · ${song.name}');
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
                color: MeiloSkin.elevated(dark),
                borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
              ),
              child: Text(
                '重试',
                style: MeiloType.style(
                  size: MeiloSkin.cardTitle,
                  weight: FontWeight.w600,
                  color: MeiloSkin.text(dark),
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

/// 两段式 Apple 风格半透明胶囊（热门 / 发布时间）。
///
/// 选中段换成一块 22% 白的实心胶囊，未选中段只有 65% 白字 —— 一整排控件
/// 只允许有一个「亮块」，多一个就分不清当前选的是哪边。
class _SortPill extends StatelessWidget {
  const _SortPill({
    required this.hotKey,
    required this.latestKey,
    required this.sort,
    required this.onChanged,
  });

  final Key hotKey;
  final Key latestKey;
  final ArtistSort sort;
  final ValueChanged<ArtistSort> onChanged;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    Widget segment(String label, ArtistSort value, Key key) {
      final active = sort == value;
      return Pressable(
        key: key,
        onTap: () => onChanged(value),
        builder: (context, pressed) => AnimatedContainer(
          duration: Motion.fast,
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: active
                ? Colors.white.withValues(alpha: 0.22)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: MeiloType.caption1(tracking).copyWith(
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: Colors.white.withValues(
                alpha: active ? 1.0 : (pressed ? 0.85 : 0.65),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          segment('热门', ArtistSort.hot, hotKey),
          segment('发布时间', ArtistSort.latest, latestKey),
        ],
      ),
    );
  }
}

/// 音源平台选择表：列出 [ArtistDetailService.switchableSources]，当前平台打勾。
///
/// 点一行就把那个平台作为结果 pop 回去，由页面去真正换人 —— 表自己不取数，
/// 关掉之后页面还是原来那一页，换源失败不会留下半张表。
class _SourceSheet extends StatelessWidget {
  const _SourceSheet({
    required this.active,
    required this.busy,
    required this.artistName,
  });

  final MusicSearchSource active;
  final bool busy;
  final String artistName;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return Theme(
      data: Theme.of(context).copyWith(brightness: Brightness.dark),
      child: IosSheetPlate(
        dark: true,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const IosSheetGrip(dark: true),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '切换音源平台',
                      style: MeiloType.title3(tracking).copyWith(
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      artistName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeiloType.footnote(
                        tracking,
                      ).copyWith(color: Colors.white.withValues(alpha: 0.55)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              for (final source in ArtistDetailService.switchableSources)
                _row(context, source, tracking),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, MusicSearchSource source, double tracking) {
    final isActive = source == active;
    return Pressable(
      key: ValueKey<String>('artist-source-${source.id}'),
      onTap: busy || isActive
          ? null
          : () {
              HapticFeedback.selectionClick();
              Navigator.of(context).pop(source);
            },
      builder: (context, pressed) => Container(
        height: 52,
        margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: pressed && !isActive
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(MeiloSkin.radiusCard),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                source.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeiloType.style(
                  size: 17,
                  weight: isActive ? FontWeight.w600 : FontWeight.w400,
                  color: Colors.white.withValues(alpha: isActive ? 1.0 : 0.86),
                  tracking: tracking,
                ),
              ),
            ),
            if (isActive)
              const Icon(AppIcons.check, size: 20, color: Colors.white),
          ],
        ),
      ),
    );
  }
}

/// 「全部专辑」表：排序口径 + 单曲/EP 筛选 + 两列网格。
///
/// 页面横排只摆得下前几张，专辑多的歌手（周杰伦 48 张）需要一处能翻全的地
/// 方；这里点一张就把那张 pop 回页面，走同一条打开专辑的链路。
class _AllAlbumsSheet extends StatefulWidget {
  const _AllAlbumsSheet({required this.albums, required this.fallbackCover});

  final List<ArtistAlbum> albums;
  final String fallbackCover;

  @override
  State<_AllAlbumsSheet> createState() => _AllAlbumsSheetState();
}

class _AllAlbumsSheetState extends State<_AllAlbumsSheet> {
  ArtistSort _sort = ArtistSort.hot;

  /// 0 全部 / 1 专辑 / 2 单曲与 EP。
  int _filter = 0;

  List<ArtistAlbum> get _visible {
    final filtered = <ArtistAlbum>[
      for (final a in widget.albums)
        if (_filter == 0 ||
            (_filter == 1 ? !isArtistSingleOrEp(a) : isArtistSingleOrEp(a)))
          a,
    ];
    return sortArtistAlbums(filtered, _sort);
  }

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    final albums = _visible;
    final height = MediaQuery.sizeOf(context).height * 0.82;
    return Theme(
      data: Theme.of(context).copyWith(brightness: Brightness.dark),
      child: SizedBox(
        height: height,
        child: IosSheetPlate(
          dark: true,
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const IosSheetGrip(dark: true),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 12, 8),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '全部专辑 (${widget.albums.length})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeiloType.title3(tracking).copyWith(
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      Pressable(
                        key: const ValueKey('artist-albums-sheet-close'),
                        onTap: () => Navigator.of(context).maybePop(),
                        builder: (context, pressed) => SizedBox(
                          width: 40,
                          height: 40,
                          child: Center(
                            child: Icon(
                              AppIcons.close,
                              size: 20,
                              color: Colors.white.withValues(
                                alpha: pressed ? 1.0 : 0.6,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: <Widget>[
                      _SortPill(
                        hotKey: const ValueKey('artist-albums-sort-hot'),
                        latestKey: const ValueKey('artist-albums-sort-latest'),
                        sort: _sort,
                        onChanged: (next) {
                          if (next == _sort) return;
                          HapticFeedback.selectionClick();
                          setState(() => _sort = next);
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 32,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    children: <Widget>[
                      _filterChip('全部', 0, tracking),
                      _filterChip('专辑', 1, tracking),
                      _filterChip('单曲与 EP', 2, tracking),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: albums.isEmpty
                      ? Center(
                          child: Text(
                            '当前分类暂无专辑',
                            style: MeiloType.footnote(tracking).copyWith(
                              color: Colors.white.withValues(alpha: 0.55),
                            ),
                          ),
                        )
                      : GridView.builder(
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                mainAxisSpacing: 16,
                                crossAxisSpacing: 14,
                                childAspectRatio: 0.68,
                              ),
                          itemCount: albums.length,
                          itemBuilder: (context, index) =>
                              _albumTile(albums[index], tracking),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _filterChip(String label, int value, double tracking) {
    final active = _filter == value;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Pressable(
        key: ValueKey<String>('artist-albums-filter-$value'),
        onTap: () {
          if (_filter == value) return;
          HapticFeedback.selectionClick();
          setState(() => _filter = value);
        },
        builder: (context, pressed) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active
                ? Colors.white.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
            border: Border.all(
              color: Colors.white.withValues(alpha: active ? 0.24 : 0.10),
            ),
          ),
          child: Text(
            label,
            style: MeiloType.caption1(tracking).copyWith(
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: Colors.white.withValues(
                alpha: active ? 1.0 : (pressed ? 0.85 : 0.65),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _albumTile(ArtistAlbum album, double tracking) {
    return AppleCardPressable(
      key: ValueKey<String>('artist-albums-sheet-${album.id}-${album.mid}'),
      onTap: () {
        HapticFeedback.selectionClick();
        Navigator.of(context).pop(album);
      },
      pressedScale: 0.96,
      borderRadius: 12,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: CoverArt(
              url: album.cover.isNotEmpty ? album.cover : widget.fallbackCover,
              expand: true,
              radius: 12,
              placeholderColor: MeiloSkin.placeholder(true),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            album.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: MeiloType.footnote(tracking)
                .copyWith(color: Colors.white, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 2),
          Text(
            [
              if (album.date.isNotEmpty) album.date,
              if (album.trackCount > 0) '${album.trackCount} 首',
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeiloType.caption1(tracking)
                .copyWith(color: Colors.white.withValues(alpha: 0.55)),
          ),
        ],
      ),
    );
  }
}
