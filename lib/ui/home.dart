import 'dart:async';
import 'dart:math' as math;

import 'ios/app_icons.dart';
import 'ios/context_menu.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' show GlassBackdropGroup;

import '../account/account_platform.dart';
import '../account/account_store.dart';
import '../app_mode.dart';
import '../core/net_image.dart';
import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../core/skin_controller.dart';
import '../echo_categories.dart';
import '../home_feed.dart';
import '../models.dart';
import '../music_feed.dart';
import '../music_book.dart';
import '../music_platform.dart';
import '../playlist_pages.dart';
import '../queue.dart';
import '../remote_catalog.dart';
import '../song_queue.dart';
import '../state.dart';
import 'common.dart';
import 'music_source_sheet.dart';
import 'shelf.dart';
import 'snap_row.dart';
import 'toast.dart';

// ── 源码常量（MeiloX，逐条标出处，别凭印象改）──────────────────────────────
//
// 两页都显式传 backgroundColor = if (isDark) groupedBackground else White
// （HomeScreen.kt:216、FindMusicScreen.kt:92），所以浅色是纯白而不是分组背景的
// #F2F2F7 —— 该取值已提升为 MeiloSkin.plainPage，首页与发现页共用。

/// 大标题盒顶到安全区的距离 66dp（略大于 62dp 工具栏内容高）。
///
/// 顶栏按钮常驻悬浮后标题只需让开工具栏本体，66dp 令静止态留白自然不松垮，
/// 也不会与顶栏右侧按钮重叠。
const double _kTitleInset = 66;

/// 大标题盒底 → 问候语盒顶：Apple Music 首页把问候语紧贴大标题，收紧到 18dp，
/// 不再留下原先 57dp 那一大片空顶（原版实测值仅作历史参照）。
const double _kTitleToGreeting = 18;

/// 板块间距 24dp（HomeScreen.kt:241 的 spacedBy(24.dp)）。
const double _kBlockSpacing = 24;

/// 板块标题纵向 padding 12dp（HomeSectionTitlePadding，Dimensions.kt:19）。
const double _kSectionPadV = 12;

/// 横滑行卡间距 12dp（HomeCardSpacing，Dimensions.kt）。
const double _kCardSpacing = 12;

// 外层已预载上下各 640dp，横向只提前准备约半张卡片。
const _rowCache = ScrollCacheExtent.pixels(96);

/// 首页方卡：封面圆角 8dp、外描边 0.5dp #8E8E93 α0.35（PlaylistCard.kt:162-166）。
const double _kSquareRadius = 8;
const Color _kCoverStroke = Color(0x598E8E93);

/// 封面与标题间距 8dp（PlaylistCard.kt:164）。
const double _kSquareTextGap = 8;

/// 首页首块是 MeiloX 的 RecommendCard：240×300、圆角 12
/// （RecommendCardWidth/Height/CornerRadius，Dimensions.kt:11-16）。
///
/// 宽度 = min(240, viewport − 16×2 − 36)：手机恒为 240（240 + 12 间距 + 16 左内距
/// + 36 露出下一张 = 304，360 屏还剩 56 的呼吸），只有窄屏才按式子收。
const double _kRecommendWidth = 240;
const double _kRecommendHeight = 300;
const double _kRecommendRadius = 12;

/// 封面高 = 卡高 − 反射带 60（HomeCoverImage.size(cardWidth, clearArtworkHeight)，
/// RecommendCard.kt:101-104）。
const double _kRecommendCover = _kRecommendHeight - 60;

/// 反射带：镜像本体只占 60dp（RecommendCardReflectionHeight，Dimensions.kt:11-16），
/// 但它和上方 60dp 的压暗过渡同属一层 120dp 贴底的蒙版（RecommendCard.kt:225-243）。
const double _kReflectHeight = 60;
const double _kReflectLayer = _kReflectHeight * 2;

/// 反射整层再铺黑 α0.30，且这一层由透明渐入 —— 等价于「黑 α0.30 在卡底 60dp
/// 里从无到有」（RecommendCard.kt:155、:233-241）。
const Color _kReflectInk = Color(0x4D000000);

/// 饱和度 ×1.5 的 4×5 颜色矩阵（ColorMatrix().setSaturation(1.5f)，:180）。
const ColorFilter _kSaturate15 = ColorFilter.matrix(<double>[
  1.3935, -0.3575, -0.0360, 0, 0, //
  -0.1065, 1.1425, -0.0360, 0, 0, //
  -0.1065, -0.3575, 1.4640, 0, 0, //
  0, 0, 0, 1, 0, //
]);

/// 卡底压暗带 120dp：Transparent → Black α0.38，标题压在这层上。
const double _kScrimHeight = 120;
const Color _kScrimEnd = Color(0x61000000);

/// Apple Music「为你精选」纵向编辑大卡：224×286、圆角 14。
const double _kTopPicksWidth = 224;
const double _kTopPicksHeight = 286;
const double _kTopPicksRadius = 14;

/// 一行最多露 12 张，再多也没人横滑到底。
const int _kRowLimit = 12;

/// 每日推荐取源站热度前三：240 的卡一次只见一张半，三张刚好一段路。
const int _kRecommendCount = 3;

/// 题材板块至少要 3 本才成「排」，否则跳过。
const int _kMinGenreBooks = 3;

/// 首页至少 3 排，不够就用演播者兜底 —— 一屏只有两块会显得源站没内容。
const int _kMinBlocks = 3;

/// 「继续聆听」取 5 首：再多，歌单就被挤到第二屏去了。
const int _kSongRows = 5;

/// 用户在「外观」页调的字间距是**绝对值**（默认 0.7），源码字号表里的 tracking
/// 是相对基准的档位。两者相加才是这一档的最终字距，直接取表格值会把用户的
/// 设置吞掉。
double _track(BuildContext context, double table) {
  final base =
      SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
  return base - MeiloType.defaultTracking + table;
}

/// 从 rid / 本地书 id 里抠出源站的数字 id。
///
/// `wy:1901371647` → 1901371647；`w1901371647` → 1901371647；
/// `mg:123:456` → 123（咪咕的 contentId）。拿不到就 0 —— 调用方（长按菜单的
/// 收藏 / 入队）认的是 [MusicSong.playRid]，id 只是给「按 id 现拼 rid」那几条
/// 老链路兜底，不能是随手编的假号。
int _songIdOf(String rid, String bookId) {
  for (final raw in <String>[rid, bookId]) {
    final match = RegExp(r'\d+').firstMatch(raw);
    if (match == null) continue;
    final parsed = int.tryParse(match.group(0)!);
    if (parsed != null) return parsed;
  }
  return 0;
}

/// 是否处于音乐模式。**不用 ModeScope.of**：它在没有 ModeScope 时返回「音乐」，
/// 而既有 UI 测试直接 pump 这两个页面、不挂 scope，断言的全是听书内容；
/// 这里在没有 scope 时退回听书，真实 App 的默认模式仍由 ModeController 决定。
bool _musicMode(BuildContext context) =>
    ModeScope.maybeOf(context)?.isMusic ?? false;

/// 秒 → m:ss。没有时长（<=0）返回空串：行右端宁可不显示，也不显示 0:00。
String _mmss(int seconds) {
  if (seconds <= 0) return '';
  final rest = (seconds % 60).toString().padLeft(2, '0');
  return '${seconds ~/ 60}:$rest';
}

/// 首页：MeiloX HomeScreen 的 Flutter 落地。
///
/// 版式照 docs/meilox-src/03a-home-find.md（下称「规格」）：静态大标题 + 问候语 +
/// 158×200 满铺封面横滑卡 + 其余「20/22 Bold 标题 + 方卡横排」，横滑行没有
/// 「更多 ›」入口。
///
/// 大标题**不折叠**：原版实机截图里它和内容一起滚，顶栏没有第二个小标题，
/// 所以标题做成滚动流里的普通一格，不再挂 ValueNotifier 监听滚动。
///
/// 内容区一律不透明：玻璃只允许出现在底栏、迷你播放条与播放页小圆按钮上
/// （docs/ui-design.md）。
class HomeView extends StatefulWidget {
  const HomeView({
    super.key,
    required this.state,
    required this.palette,
    required this.onOpenBook,
    required this.onOpenLibrary,
    required this.onOpenSearch,
    this.onOpenPlaylist,
    this.onOpenDaily,
    this.onOpenHistory,
    this.onOpenAccount,
    this.onOpenReplay,
    this.loadFeed,
    this.loadPlaylist,
    this.loadPlaylistPage,
  });

  final AppState state;

  /// 契约参数，首页不用：整屏取色只发生在播放页与迷你条。
  final CoverPalette palette;

  final Future<void> Function(String bookId) onOpenBook;

  /// 契约保留：MeiloX 首页既没有「更多」也没有搜索框（HomeScreen.kt:606-616，
  /// 搜索是底栏的独立动作），这两个入口暂时没有落点。
  final VoidCallback onOpenLibrary;
  final VoidCallback onOpenSearch;

  /// 歌单 / 榜单卡片点击：Shell 会压一层 MusicPlaylistPage。这里留成可空只为
  /// 不惊动既有测试 —— 测试里直接 pump 这两个页面时不带该参数，写成 required
  /// 会让整个测试文件编译不过（测试只读）。
  final ValueChanged<MusicPlaylist>? onOpenPlaylist;

  /// 允许用可控的异步响应验证乱序到达、滚动和快捷播放。
  final Future<MusicFeed> Function(MusicPlatform, String?)? loadFeed;
  final Future<List<MusicSong>> Function(MusicPlaylist)? loadPlaylist;
  final PlaylistPageFetcher? loadPlaylistPage;

  /// 「每日推荐 · 查看全部」：Shell 压一层完整竖排列表页。
  final void Function(List<MusicSong> songs)? onOpenDaily;

  /// 继续聆听 / 书库里点一条（可能是带多回的有声书）：按记录的回次续播；
  /// 没给就退回 [onOpenBook]（单曲 ep=1 时两者等价）。
  final Future<void> Function(String bookId, int ep)? onOpenHistory;

  /// 大标题行右侧的圆形账号头像：可选，没给就不画（老测试照旧编译）。
  final VoidCallback? onOpenAccount;

  /// 音乐模式下大标题行右侧的「音乐回忆 / Replay」入口：可选。
  final VoidCallback? onOpenReplay;

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  /// 折叠进度只驱动顶栏这一小块；滚动本身绝不 setState 整页。
  /// 听书与音乐各用一套控制器，切模式不再互相污染滚动位置/折叠进度。
  final ScrollController _bookScroll = ScrollController();
  late final ScrollController _musicScroll = ScrollController(
    onAttach: (p) => p.isScrollingNotifier.addListener(_onMusicActivity),
    onDetach: (p) => p.isScrollingNotifier.removeListener(_onMusicActivity),
  );
  final ValueNotifier<double> _bookCollapse = ValueNotifier<double>(0);
  final ValueNotifier<double> _musicCollapse = ValueNotifier<double>(0);

  /// _resetCollapse 可能在 build() 中被调用；复位必须推迟到帧后，同一帧内
  /// 每种模式只排一次 postFrameCallback，避免重复 jumpTo / 通知监听器。
  bool _resetBookCollapseScheduled = false;
  bool _resetMusicCollapseScheduled = false;

  ScrollController get _scroll => _musicMode(context) ? _musicScroll : _bookScroll;
  ValueNotifier<double> get _collapse =>
      _musicMode(context) ? _musicCollapse : _bookCollapse;

  void _bindScroll() {
    _bookScroll.addListener(_onBookScroll);
    _musicScroll.addListener(_onMusicScroll);
  }

  void _unbindScroll() {
    _bookScroll.removeListener(_onBookScroll);
    _musicScroll.removeListener(_onMusicScroll);
  }

  void _onBookScroll() => _syncCollapse(_bookScroll, _bookCollapse);
  void _onMusicScroll() {
    _syncCollapse(_musicScroll, _musicCollapse);
    // jumpTo(0) 不一定改变 isScrollingNotifier。
    if (_feedsDeferred && _musicScroll.offset <= 0.5) _onMusicActivity();
  }

  void _syncCollapse(ScrollController controller, ValueNotifier<double> progress) {
    if (!controller.hasClients) return;
    final p = (controller.offset / IosKit.collapseDistance).clamp(0.0, 1.0);
    if ((p - progress.value).abs() <= 0.004) return;
    progress.value = p;
  }

  /// 骨架 / 错误态没有可滚内容：进态前把对应模式的折叠进度与滚动偏移归零，
  /// 防止顶栏停在上一屏的折叠态永久下不来。
  void _resetCollapse(bool music) {
    final ScrollController controller = music ? _musicScroll : _bookScroll;
    final ValueNotifier<double> progress = music ? _musicCollapse : _bookCollapse;
    if (!((controller.hasClients && controller.offset != 0) || progress.value != 0)) {
      return;
    }
    // build() 中不能同步 jumpTo / 改 ValueNotifier（会触发
    // setState() or markNeedsBuild() called during build）；推迟到帧后并防重入。
    final bool scheduled = music
        ? _resetMusicCollapseScheduled
        : _resetBookCollapseScheduled;
    if (scheduled) return;
    if (music) {
      _resetMusicCollapseScheduled = true;
    } else {
      _resetBookCollapseScheduled = true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (music) {
        _resetMusicCollapseScheduled = false;
      } else {
        _resetBookCollapseScheduled = false;
      }
      if (!mounted) return;
      if (controller.hasClients && controller.offset != 0) {
        controller.jumpTo(0);
      }
      if (progress.value != 0) progress.value = 0;
    });
  }

  /// 首页数据来自源站现拉；HomeFeed 自带进程内缓存，发现页拉过就直接复用。
  HomeFeed? _feed;
  bool _failed = false;

  /// 首页推荐当前的来源配置：开着的平台 + 显示顺序。
  ///
  /// 真值在 [AppState.homeRecEnabledIds] / [AppState.homeRecOrderIds]，进页面时
  /// 用 [MusicSources.resolve] 还原 ——「认不出的 id / 新增平台 / 全被关掉」这些
  /// 容错都在那一层做，这里只管渲染。
  MusicSources _sources = MusicSources.defaults;

  /// 已取到内容的平台。渲染顺序不看这个 map，走 [_sources].enabled。
  final Map<MusicPlatform, MusicFeed> _feeds = <MusicPlatform, MusicFeed>{};

  /// 正在浏览的快照。后到的源允许追加，插到已显示分区之前则等回顶再合并。
  final _visibleFeeds = <MusicPlatform, MusicFeed>{};
  bool _feedsDeferred = false;
  bool _waitForTop = false;

  void _onMusicActivity() {
    if (!_feedsDeferred || !_musicScroll.hasClients) return;
    final position = _musicScroll.position;
    if (position.isScrollingNotifier.value ||
        (_waitForTop && position.pixels > 0.5)) {
      return;
    }
    // 列表可能在布局过程中结束回弹。
    scheduleMicrotask(() {
      if (mounted && _feedsDeferred) _publishFeeds();
    });
  }

  void _publishFeeds() {
    final position = _musicScroll.hasClients ? _musicScroll.position : null;
    if (position != null && position.isScrollingNotifier.value) {
      _feedsDeferred = true;
      _waitForTop = false;
      return;
    }
    final order = _sources.enabled;
    final lastVisible = position != null && position.pixels > 0.5
        ? order.lastIndexWhere(_visibleFeeds.containsKey)
        : -1;
    _feedsDeferred = false;
    for (var i = 0; i < order.length; i++) {
      final platform = order[i];
      final feed = _feeds[platform];
      if (feed == null || identical(feed, _visibleFeeds[platform])) continue;
      if (i <= lastVisible) {
        _feedsDeferred = true;
      } else {
        _visibleFeeds[platform] = feed;
      }
    }
    _waitForTop = _feedsDeferred;
    setState(() {});
  }

  /// 取数失败的平台。一家挂了不该让整屏变错误页 —— 其余几家还有内容。
  final Set<MusicPlatform> _failedOf = <MusicPlatform>{};

  bool _musicLoading = false;

  /// 全部平台都没内容才算失败（错误页只在这时出现）。
  bool _musicFailed = false;

  /// 是否已发起过取数：骨架与错误页靠它区分「还没开始」与「取完了」。
  bool _musicStarted = false;

  /// 单调递增的音乐推荐请求代号：源配置切换、重试或刷新时递增，
  /// 异步返回后校验代号与平台开关，避免旧请求晚回写脏数据。
  int _musicGen = 0;

  /// 登录态是否已至少读取过一次，避免冷启动时 _syncSourcesFromState
  /// 抢在 _ensureMusic 读完 cookie 之前以游客态触发并发拉取。
  bool _cookiesLoaded = false;

  /// 各平台的登录 cookie（键是 MusicPlatform.id）。首页要它，「每日推荐」
  /// 才是这个账号的每日推荐，而不是游客热榜。
  Map<String, String?> _cookies = const <String, String?>{};

  AppState get _state => widget.state;

  @override
  void initState() {
    super.initState();
    _bindScroll();
    _feed = HomeFeed.cached;
    // 书单不在这儿拉：默认模式是音乐，一进 App 就去请求书目是白跑一趟网络。
    // 什么时候拉由 didChangeDependencies 按当前模式决定。
    // 只听结构性变更（切歌 / 改设置 / 来源列表变化），不再订阅每 200ms
    // 滴答一次的原始 state：进度 tick 不该把整页重排 + 补拉一遍。
    widget.state.structuralChanges.addListener(_syncSourcesFromState);
  }

  @override
  void dispose() {
    widget.state.structuralChanges.removeListener(_syncSourcesFromState);
    _quickPlayTarget.dispose();
    _unbindScroll();
    _bookScroll.dispose();
    _musicScroll.dispose();
    _bookCollapse.dispose();
    _musicCollapse.dispose();
    super.dispose();
  }

  /// 来源设置可能在首页第一次构建之后才从磁盘读回来（Shell 的 _boot 是
  /// fire-and-forget），也可能被别的页面改掉。只在这两个列表真的变了时才
  /// 重排并补拉，否则播放进度一更新就把整页重建一遍。
  void _syncSourcesFromState() {
    final next = MusicSources.resolve(
      enabledIds: _state.homeRecEnabledIds,
      orderIds: _state.homeRecOrderIds,
    );
    if (_sameSources(next, _sources)) return;
    _sources = next;
    if (!mounted) return;
    setState(() {
      _feeds.removeWhere((platform, _) => !next.isOn(platform));
      _visibleFeeds
        ..clear()
        ..addAll(_feeds);
      _feedsDeferred = false;
      _failedOf.removeWhere((platform) => !next.isOn(platform));
    });
    if (_musicStarted && _cookiesLoaded) {
      unawaited(_loadMissing());
    }
  }

  static bool _sameSources(MusicSources a, MusicSources b) {
    if (a.enabled.length != b.enabled.length ||
        a.order.length != b.order.length) {
      return false;
    }
    for (var i = 0; i < a.enabled.length; i++) {
      if (a.enabled[i] != b.enabled[i]) return false;
    }
    for (var i = 0; i < a.order.length; i++) {
      if (a.order[i] != b.order[i]) return false;
    }
    return true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 模式是全局开关，用户可能在别的页面切过来，所以每次依赖变化都重新对一次。
    if (_musicMode(context)) {
      unawaited(_ensureMusic());
      return;
    }
    if (_feed == null && !_failed) _load();
  }

  /// 取音乐：按 [_sources] 逐个平台拉，命中进程内缓存就直接上屏。
  Future<void> _ensureMusic() async {
    _sources = MusicSources.resolve(
      enabledIds: _state.homeRecEnabledIds,
      orderIds: _state.homeRecOrderIds,
    );
    if (_musicStarted) return;
    _musicStarted = true;
    final gen = ++_musicGen;
    // 先把登录态读出来再取数：cookie 决定「每日推荐」是个性化还是游客口径，
    // 顺序反了就会先上屏一份游客歌单、再被账号那份顶掉，闪一次。
    final cookies = await _readCookies();
    if (!mounted || gen != _musicGen) return;
    _cookies = cookies;
    _cookiesLoaded = true;
    var cacheHit = false;
    for (final platform in _sources.enabled) {
      final cached = MusicFeed.cachedOf(
        platform,
        cookie: _cookies[platform.id],
      );
      if (cached != null) {
        _feeds[platform] = cached;
        cacheHit = true;
      }
    }
    // 命中缓存时 [_loadMissing] 走的是「无事可做」那条早返回，不会 setState；
    // 这里补一次，否则首屏会一直停在骨架上（有缓存却显示不出来）。
    if (cacheHit) _publishFeeds();
    await _loadMissing();
  }

  /// 读一次账号档，按音乐平台 id 摊成 cookie 表。
  ///
  /// 账号存在本机（AccountStore），各页面各自读一次 —— 与发现页、书架同口径，
  /// Shell 里不引入 account 依赖。读盘失败就当全未登录，首页照常可用。
  Future<Map<String, String?>> _readCookies() async {
    Map<String, String?> out = <String, String?>{};
    try {
      final book = await const AccountStore().load();
      out = <String, String?>{
        for (final p in MusicPlatform.values)
          if (_accountOf(p) != null) p.id: book.cookieOf(_accountOf(p)!),
      };
    } catch (_) {
      // 当作未登录
    }
    return out;
  }

  /// 音乐平台 → 账号平台。两套 id 不同（wy/qq/kg vs netease/qq/kugou），
  /// 靠 [MusicPlatform.accountId] 映射，不能直接比 id。
  static AccountPlatform? _accountOf(MusicPlatform p) {
    final id = p.accountId;
    return id == null ? null : AccountPlatform.byId(id);
  }

  Future<MusicFeed> _fetchFeed(MusicPlatform platform) {
    final cookie = _cookies[platform.id];
    return widget.loadFeed?.call(platform, cookie) ??
        MusicFeed.load(platform: platform, cookie: cookie);
  }

  /// 请求并发，优先显示已有缓存和最先可用的内容，慢源不阻塞首屏。
  Future<void> _loadMissing() async {
    final gen = ++_musicGen;
    final missing = <MusicPlatform>[
      for (final platform in _sources.enabled)
        if (!_feeds.containsKey(platform) && !_failedOf.contains(platform))
          platform,
    ];
    if (missing.isEmpty) {
      _syncMusicSeed();
      if (mounted && (_musicLoading || _musicFailed != _feeds.isEmpty)) {
        setState(() {
          _musicLoading = false;
          _musicFailed = _feeds.isEmpty;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _musicLoading = true;
        _musicFailed = false;
      });
    }
    await Future.wait(<Future<void>>[
      for (final platform in missing) _loadOneMusic(gen, platform),
    ]);
    if (!mounted || gen != _musicGen) return;
    _syncMusicSeed();
    _musicLoading = false;
    _musicFailed = _feeds.isEmpty;
    _publishFeeds();
  }

  Future<void> _loadOneMusic(int gen, MusicPlatform platform) async {
    try {
      final feed = await _fetchFeed(platform);
      if (!mounted || gen != _musicGen || !_sources.isOn(platform)) return;
      if (feed.isEmpty) {
        _failedOf.add(platform);
        return;
      }
      _feeds[platform] = feed;
      _publishFeeds();
    } catch (_) {
      if (!mounted || gen != _musicGen || !_sources.isOn(platform)) return;
      _failedOf.add(platform);
    }
  }

  /// 把首页这几份歌列表记成「下一首」的兜底（消费方见 player.dart 的
  /// [promoteMusicSeed]）。
  ///
  /// 为什么首页要管这件事：冷启动恢复出来的播放是**单曲队列**，队列里根本没有
  /// 下一首；用户按「下一首」时引擎得拿一条现成的列表补目标。历史排前面（那是
  /// 他刚听过的），再接各平台每日推荐 —— 于是「下一首」接的是上一次往下听的顺序。
  void _syncMusicSeed() => _state.setMusicSeed(_seedBooks());

  // setMusicSeed 取满 40 条就会停止，不用给整张首页构造播放对象。
  Iterable<BookAudio> _seedBooks() sync* {
    yield* _state.history
        .where((h) => isMusicBookId(h.id))
        .map((h) => _state.book(h.id))
        .whereType<BookAudio>()
        .where((b) => b.total <= 1);
    for (final platform in _sources.enabled) {
      final feed = _feeds[platform];
      if (feed == null) continue;
      yield* feed.news.map(musicBook);
      for (final section in feed.sections) {
        yield* section.songs.map(musicBook);
      }
    }
  }

  /// 重试要清缓存：上一轮可能只成功了一半，不清就会一直拿到同一份残缺结果。
  void _retryMusic() {
    MusicFeed.clearCache();
    final gen = ++_musicGen;
    setState(() {
      _feeds.clear();
      _visibleFeeds.clear();
      _feedsDeferred = false;
      _failedOf.clear();
      _musicFailed = false;
      _musicLoading = true;
    });
    // 重试也要重读账号：用户可能刚才在设置里登录了，重试是重新认得他的机会。
    unawaited(
      _readCookies().then((c) {
        if (!mounted || gen != _musicGen) return;
        _cookies = c;
        _cookiesLoaded = true;
        unawaited(_loadMissing());
      }),
    );
  }

  /// 下拉刷新（音乐模式）：清缓存 → 重读账号 → 重取三家。
  ///
  /// 保留屏上的快照，等各家都返回再合并，避免下拉动画中途反复重排。
  Future<void> _refreshMusic() async {
    MusicFeed.clearCache();
    final gen = ++_musicGen;
    final c = await _readCookies();
    if (!mounted || gen != _musicGen) return;
    _cookies = c;
    _cookiesLoaded = true;
    await Future.wait(<Future<void>>[
      for (final platform in _sources.enabled) _reloadMusic(gen, platform),
    ]);
    if (!mounted || gen != _musicGen) return;
    _syncMusicSeed();
    // 全程都失败且原先也没有内容时才落到错误页；有旧数据就继续显示旧的。
    _musicLoading = false;
    _musicFailed = _feeds.isEmpty;
    _publishFeeds();
  }

  /// 强制重取一家（[MusicFeed.load] 没有 force 参数，它的强制入口就是「不读
  /// 缓存直接 load」，缓存已在上面统一清掉）。
  ///
  /// 失败/空结果直接返回：刷新失败不该把已经上屏的内容换成错误页。
  Future<void> _reloadMusic(int gen, MusicPlatform platform) async {
    try {
      final feed = await _fetchFeed(platform);
      if (!mounted ||
          gen != _musicGen ||
          !_sources.isOn(platform) ||
          feed.isEmpty) {
        return;
      }
      _feeds[platform] = feed;
      _failedOf.remove(platform);
    } catch (_) {
      // 保留旧数据，下一次下拉再试。
    }
  }

  /// 下拉刷新（听书模式）：清缓存后重取书目。
  ///
  /// [HomeFeed.invalidate] 只清进程内缓存，[_load] 成功后才整份替换 [_feed]，
  /// 所以刷新期间列表一直挂在屏上，刷新控件不会随骨架一起被卸载。
  Future<void> _refreshBook() async {
    HomeFeed.invalidate();
    await _load();
  }

  /// 「推荐来源」那一行：左边说明，右边一枚当前口径的药丸。
  Widget _sourceBar(BuildContext context, bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        MeiloSkin.pagePad,
        0,
        MeiloSkin.pagePad,
        4,
      ),
      child: Row(
        children: <Widget>[
          Text(
            '推荐来源',
            style: MeiloType.style(
              size: 13,
              lineHeight: 18,
              weight: FontWeight.w400,
              tracking: _track(context, 0),
              color: MeiloSkin.sub(isDark),
            ),
          ),
          const Spacer(),
          SourcePill(
            label: _sources.chipLabel,
            dark: isDark,
            onTap: _openSourceSheet,
          ),
        ],
      ),
    );
  }

  /// 历史条目是不是一首歌：本地库 id 的首字母定源（remote_catalog.dart），
  /// 而只有三个音乐平台的 id 前缀能被 [MusicPlatform] 认出来。
  static bool _isMusicEntry(HistoryEntry entry) {
    final sourceId = RemoteBook.sourceOfLocalId(entry.id);
    if (sourceId == null) return false;
    return MusicPlatform.tryOf(sourceId) != null;
  }

  /// 改来源：立刻落盘（[_state]），界面按新顺序重排。
  void _applySources(MusicSources next) {
    // setHomeRecSources 同步通知 _syncSourcesFromState，补拉也只走那一次。
    _state.setHomeRecSources(
      enabledIds: next.enabledIds,
      orderIds: next.orderIds,
    );
  }

  /// 在顺序表里把第 [from] 个挪到第 [to] 个位置。
  /// 来源选择表：勾选开着哪几家 + 上下调顺序（顺序即首页板块顺序）。
  /// 具体 UI 在 [showMusicSourceSheet]（与发现页共用一份）。
  Future<void> _openSourceSheet() => showMusicSourceSheet(
    context,
    sources: _sources,
    onChanged: _applySources,
  );

  /// 点歌先把歌拼成一张单集专辑塞进内存库，再走 Shell 的开播链路；写法与
  /// search.dart / music_playlist.dart 逐字一致 —— 单曲的集表不需求网络。
  ///
  /// [from] 是这一排卡片本身：它就是本次的播放队列。不排队列的话
  /// `PlayQueue` 里只剩当前这一首，「下一首」按下去没有任何反应。
  Future<void> _openSong(MusicSong song, List<MusicSong> from) async {
    final book = musicBook(song);
    enqueueSongs(_state, from, song);
    await widget.onOpenBook(book.id);
  }

  final _quickPlayTarget = ValueNotifier<MusicPlaylist?>(null);
  int _quickPlayGen = 0;

  void _openPlaylist(MusicPlaylist playlist) {
    _quickPlayGen++;
    _quickPlayTarget.value = null;
    widget.onOpenPlaylist?.call(playlist);
  }

  Future<void> _quickPlay(MusicPlaylist playlist) async {
    if (_quickPlayTarget.value == playlist) return;
    final gen = ++_quickPlayGen;
    _quickPlayTarget.value = playlist;
    final ticker = TickerMode.getValuesNotifier(context);
    final queue = _state.queue;
    final intents = _state.playIntentChanges;
    // 等歌单时用户已切歌、切页或点了另一张卡，迟到的响应不能抢走播放。
    void cancel() {
      if (!mounted || gen != _quickPlayGen) return;
      _quickPlayGen++;
      _quickPlayTarget.value = null;
    }

    void checkVisible() {
      if (!ticker.value.enabled) cancel();
    }

    queue.addListener(cancel);
    intents.addListener(cancel);
    ticker.addListener(checkVisible);
    try {
      final songs = await (widget.loadPlaylist ?? MusicFeed.songsOf)(playlist);
      if (!mounted || gen != _quickPlayGen) return;
      if (songs.isEmpty) {
        showToast('这个歌单没有取到曲目');
        return;
      }
      if (songs.first.source == MusicPlatform.migu) {
        showToast('咪咕没有试听地址');
        return;
      }
      if (!ticker.value.enabled || ModalRoute.of(context)?.isCurrent == false) return;
      queue.removeListener(cancel);
      intents.removeListener(cancel);
      ticker.removeListener(checkVisible);
      final state = _state;
      enqueueSongs(state, songs, songs.first);
      if (widget.loadPlaylist == null || widget.loadPlaylistPage != null) {
        final pages = PlaylistPages(playlist, songs, fetchPage: widget.loadPlaylistPage);
        unawaited(pages.appendToQueue(state));
      }
      await widget.onOpenBook(musicBook(songs.first).id);
    } catch (_) {
      if (mounted && gen == _quickPlayGen) showToast('播放失败，请稍后重试');
    } finally {
      intents.removeListener(cancel);
      queue.removeListener(cancel);
      ticker.removeListener(checkVisible);
      if (mounted && gen == _quickPlayGen) _quickPlayTarget.value = null;
    }
  }

  // ── 卡片长按 / 上下文菜单 ────────────────────────────────────────────────

  /// 从 MusicSong 拼一张单集专辑并收进本地库（收藏/队列都以 bookId 为单位）。
  BookAudio _adoptSong(MusicSong song) {
    final book = musicBook(song);
    _state.adoptMany(<BookAudio>[book]);
    return book;
  }

  /// 单曲的「下一首播放」：插到队列当前项之后。
  void _queueNext(MusicSong song) {
    final book = _adoptSong(song);
    _state.queue.insertNext(QueueItem(book.id, 1));
    showToast('已添加到下一首播放');
  }

  /// 单曲的「加入队列末尾」。
  void _queueAppend(MusicSong song) {
    final book = _adoptSong(song);
    _state.queue.appendItems(<QueueItem>[QueueItem(book.id, 1)]);
    showToast('已加入待播队列');
  }

  /// 收藏/取消收藏单曲。
  void _toggleSongFav(MusicSong song) {
    final book = _adoptSong(song);
    _state.toggleFavOf(book.id);
    showToast(
      _state.isFaved(book.id) ? '已收藏 · ${song.name}' : '已取消收藏 · ${song.name}',
    );
  }

  /// 听书 / 推荐卡：立即播放 + 收藏。
  void _toggleBookFav(BookMeta book) {
    // 这本书可能还没听、也没入库：把卡片上的书目一起存进快照，
    // 收藏页才画得出这一格（见 [AppState.favMetaFrom]）。
    _state.toggleFavOf(
      book.id,
      meta: AppState.favMetaFrom(book, cover: HomeFeed.coverOf(book.id) ?? ''),
    );
    showToast(
      _state.isFaved(book.id) ? '已收藏 · ${book.title}' : '已取消收藏 · ${book.title}',
    );
  }

  /// 打开单曲的 iOS 上下文菜单（每日推荐 / 继续聆听 / 推荐货架共用）。
  void _showSongMenu(BuildContext context, MusicSong song) {
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showIosContextMenu(
      context: context,
      dark: isDark,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      preview: IosContextPreviewCard(
        dark: isDark,
        coverUrl: song.cover,
        title: song.name,
        subtitle: song.subtitleCompact.isNotEmpty ? song.subtitleCompact : null,
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: '下一首播放',
          icon: AppIcons.queue,
          onTap: () => _queueNext(song),
        ),
        IosContextAction(
          label: '添加到队列末尾',
          icon: AppIcons.listBulleted,
          onTap: () => _queueAppend(song),
        ),
        IosContextAction(
          label: _state.isFaved(musicBook(song).id) ? '取消收藏' : '收藏',
          icon: _state.isFaved(musicBook(song).id)
              ? AppIcons.heartFilled
              : AppIcons.heartOutline,
          onTap: () => _toggleSongFav(song),
        ),
      ],
    );
  }

  /// 打开听书 / 推荐卡的 iOS 上下文菜单。
  void _showBookMenu(BuildContext context, BookMeta book) {
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showIosContextMenu(
      context: context,
      dark: isDark,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      preview: IosContextPreviewCard(
        dark: isDark,
        coverUrl: _coverOf(book.id),
        title: book.title,
        subtitle: book.artist.isNotEmpty ? book.artist : null,
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: '立即播放',
          icon: AppIcons.play,
          onTap: () => widget.onOpenBook(book.id),
        ),
        IosContextAction(
          label: _state.isFaved(book.id) ? '取消收藏' : '收藏',
          icon: _state.isFaved(book.id)
              ? AppIcons.heartFilled
              : AppIcons.heartOutline,
          onTap: () => _toggleBookFav(book),
        ),
      ],
    );
  }

  /// 历史行右端的时长：历史只记「听到哪」，时长在内存库那张单集表上
  /// （music_netease 把 trackSeconds 写进 Episode.duration）；取不到就空着，
  /// 不要编一个 0:00 骗用户。
  String _historyLength(HistoryEntry entry) {
    final episodes = _state.book(entry.id)?.episodes;
    if (episodes == null || episodes.isEmpty) return '';
    return _mmss(episodes.first.duration);
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final feed = await HomeFeed.load();
      if (mounted) setState(() => _feed = feed);
    } catch (_) {
      // 只把「失败」这一个事实交给界面，异常内容对用户没有意义。
      if (mounted) setState(() => _failed = true);
    }
  }

  /// 封面：本地库收录过就用本地那张（可离线），否则用远程书目自带的 URL。
  String _coverOf(String id) =>
      _state.book(id)?.cover ?? HomeFeed.coverOf(id) ?? '';

  /// 集数以源站报的为准；远程书没有本地集表，state.totalOf 会返回 0。
  int _totalOf(BookMeta book) =>
      book.episodesCount > 0 ? book.episodesCount : _state.totalOf(book.id);

  /// 问候语分档照 DateUtils.kt:43-52 —— 它在这里是**板块标题**，不是大标题下的
  /// 副标（HomeScreen.kt:346-347），所以首页大标题下面没有副标。
  static String _greeting(int hour) {
    if (hour < 6) return '夜深了';
    if (hour < 12) return '早上好';
    if (hour < 14) return '中午好';
    if (hour < 18) return '下午好';
    return '晚上好';
  }

  /// 三块数据全空也算「没拿到」：界面给重试，而不是一张空页面。
  static bool _blank(HomeFeed feed) =>
      feed.ranked.isEmpty && feed.singles.isEmpty && feed.categories.isEmpty;

  /// 「按题材」取的键本身就是源站栏目名，顺序照栏目树（EchoCategories.topNames）
  /// 而不是按书目数量：按数量排会让板块每天换位置，用户记住的「第三排是什么」
  /// 第二天就失效了。
  List<MapEntry<String, List<BookMeta>>> _genres(HomeFeed feed) {
    final order = EchoCategories.topNames;
    int rankOf(String name) {
      final i = order.indexOf(name);
      return i < 0 ? order.length : i;
    }

    final picked =
        feed.categories.entries
            .where((e) => e.value.length >= _kMinGenreBooks)
            .toList(growable: true)
          ..sort((a, b) => rankOf(a.key).compareTo(rankOf(b.key)));
    return picked.take(2).toList(growable: false);
  }

  /// 内容区起点 = 大标题盒顶（安全区 + 66）。
  ///
  /// 骨架与失败态没有下拉刷新控件，状态栏那段只能自己让，于是直接用这个合计值；
  /// 列表态把它拆成「刷新控件外面的状态栏 padding + [_kTitleInset]」两段（见
  /// [_feedList] / [_musicList]）。两种拼法结果相同，三态切换时标题不会上下跳。
  double _topInset(BuildContext context) =>
      MediaQuery.paddingOf(context).top + _kTitleInset;

  /// 顶栏右侧常驻按钮：回忆在左、账号头像最右（Apple Music 习惯）。
  ///
  /// 液态玻璃胶囊 + >=44dp 命中区，静止与上滑折叠态都悬浮不消失。
  List<Widget> _topActions(BuildContext context, bool isDark) {
    final accent = MeiloSkin.appleMusicRed(isDark);
    final actions = <Widget>[];
    if (_musicMode(context) && widget.onOpenReplay != null) {
      actions.add(
        ConstrainedBox(
          key: const ValueKey<String>('home-replay-hit'),
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Center(
            widthFactor: 1.0,
            child: Semantics(
              button: true,
              label: '音乐回忆',
              child: IosGlassPillButton(
                key: const ValueKey<String>('home-replay-btn'),
                onTap: widget.onOpenReplay,
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(AppIcons.sparkle, size: 14, color: accent),
                    const SizedBox(width: 4),
                    Text(
                      '回忆',
                      style: MeiloType.footnote(_track(context, 0)).copyWith(
                        color: accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      actions.add(const SizedBox(width: 8));
    }
    if (widget.onOpenAccount != null) {
      actions.add(
        SizedBox(
          key: const ValueKey<String>('home-account-hit'),
          width: 44,
          height: 44,
          child: Center(
            child: Semantics(
              button: true,
              label: '账号',
              child: IosGlassPillButton(
                key: const ValueKey<String>('home-account-btn'),
                onTap: widget.onOpenAccount,
                width: 38,
                height: 38,
                child: Icon(
                  AppIcons.account,
                  size: 18,
                  color: MeiloSkin.text(isDark),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return actions;
  }

  /// 页面头部：静态大标题 + 问候语。
  ///
  /// 问候语**就是首块的板块标题**（BlockWithTitle(title = getGreeting())，
  /// HomeScreen.kt:346-347），所以它和别的板块标题同一套字：20/22 Bold、
  /// padding 横 16 纵 12（HomeSectionTitlePadding，Dimensions.kt:19），
  /// 独占一行、右侧什么都不挂 —— 账号与音乐回忆按钮常驻悬浮在顶栏 actions。
  Widget _pageHeader(BuildContext context, bool isDark) {
    // 大标题与 IosTopBar 里的折叠小标题交接：大标题按 (1 - p * 2.3) 淡出
    // （p≈0.435 归零），小标题从 p>0.48 才淡入，中间没有两个「首页」同时可见的鬼影。
    Widget largeTitle = Text(
      '首页',
      key: const ValueKey<String>('home-large-title'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: MeiloType.largeTitle(_track(context, 0.40))
          .copyWith(color: MeiloSkin.text(isDark)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
          child: Row(
            children: <Widget>[
              Expanded(
                child: ValueListenableBuilder<double>(
                  valueListenable: _collapse,
                  builder: (context, p, child) => Opacity(
                    opacity: (1.0 - p * 2.3).clamp(0.0, 1.0),
                    child: child,
                  ),
                  child: largeTitle,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: _kTitleToGreeting),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: MeiloSkin.pagePad,
            vertical: _kSectionPadV,
          ),
          child: Text(
            _greeting(DateTime.now().hour),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeiloType.style(
              size: 20,
              lineHeight: 22,
              weight: FontWeight.w700,
              tracking: _track(context, -0.45),
              color: MeiloSkin.text(isDark),
            ),
          ),
        ),
      ],
    );
  }

  double _bottomInset(BuildContext context) =>
      calculateBottomInset(
        context,
        hasActiveTrack: _state.hasActiveTrack,
        measured: _state.bottomClusterHeight,
      ) +
      _kBlockSpacing; // 规格：内容 bottom = 传入值 + 24

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final Widget rawBody;
    final bool music = _musicMode(context);
    if (music) {
      rawBody = _musicPage(context, isDark);
    } else {
      final feed = _feed;
      if (feed == null) {
        _resetCollapse(false);
        rawBody = _failed
            ? _errorState(
                context,
                isDark,
                title: '未能加载今日书目',
                body: '网络暂时不可用，请稍后重试。',
                onRetry: _load,
              )
            : _skeleton(context, isDark);
      } else if (_blank(feed)) {
        _resetCollapse(false);
        rawBody = _errorState(
          context,
          isDark,
          title: '今日书目暂为空',
          body: '请稍后重试，或先前往书库收听已收藏内容。',
          onRetry: _load,
        );
      } else {
        rawBody = _feedList(context, feed, isDark);
      }
    }
    // 骨架 → 真内容之间平滑淡入，不再硬切一下。key 用「哪一态」区分：
    // 同一态内播放进度刷新不会触发淡入。
    final String phase = _musicMode(context)
        ? (_feeds.isEmpty
            ? (_musicFailed ? 'music-error' : 'music-skeleton')
            : 'music-list')
        : (_feed == null
            ? (_failed ? 'book-error' : 'book-skeleton')
            : (_blank(_feed!) ? 'book-error' : 'book-list'));
    final Widget body = AnimatedSwitcher(
      duration: Motion.of(context, const Duration(milliseconds: 220)),
      child: KeyedSubtree(key: ValueKey<String>(phase), child: rawBody),
    );

    // 下拉刷新交给 iOS 原生质感的 CupertinoSliverRefreshControl：它作为
    // CustomScrollView 的首个 sliver，跟随滚动视图的 physics；不再用 Material
    // 的 RefreshIndicator（深色主题下那颗黑转圈是它的 Android 材质，非常违和）。
    // 骨架/错误态没滚动视图，也就没得刷，不碍事。
    final Widget content = body;
    // 顶部玻璃按钮不随折叠进度变化：在 ValueListenableBuilder 外只构建一次，
    // 由闭包捕获复用，杜绝滚动每帧重建（液态玻璃的离屏合成非常昂贵）。
    final topActions = _topActions(context, isDark);
    return Stack(
      children: <Widget>[
        RepaintBoundary(child: content),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          // 回忆和账号不重叠，共用一次背景读取，避免滚动时分别采样。
          child: GlassBackdropGroup(
            child: ValueListenableBuilder<double>(
              valueListenable: _collapse,
              builder: (context, p, child) => IosTopBar(
                key: const ValueKey<String>('home-top-bar'),
                progress: p,
                title: '首页',
                includeStatusBar: true,
                backgroundColor: MeiloSkin.pageTop(isDark),
                actions: topActions,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _feedList(BuildContext context, HomeFeed feed, bool isDark) {
    // 方卡宽度按视口算（Dimensions.kt:33-35）：
    // cardSize = (viewportWidth − 16 − 36) / 2 − 12。
    final width = MediaQuery.sizeOf(context).width;
    final cardWidth = math.max(
      1.0,
      (width - MeiloSkin.pagePad - 36) / 2 - _kCardSpacing,
    );
    final blocks = _blocks(feed);

    final children = <Widget>[_pageHeader(context, isDark)];
    // 听书的「继续聆听」：历史里非歌曲的书，横滑方卡。之前听书模式首页
    // 完全不显示历史，用户听完只能去书架里翻。
    final bookHistory = _state.history
        .where((h) => !_isMusicEntry(h))
        .take(_kSongRows)
        .toList(growable: false);
    if (bookHistory.isNotEmpty) {
      children.add(const SizedBox(height: _kSectionPadV));
      children.add(
        _bookHistorySection(context, bookHistory, cardWidth, isDark),
      );
    }
    for (var i = 0; i < blocks.length; i++) {
      // 板块之间 24dp（HomeScreen.kt:241 的 spacedBy(24.dp)）；首块由问候语
      // 自己的 12dp 收尾，不再叠加。
      if (i > 0 || bookHistory.isNotEmpty) {
        children.add(const SizedBox(height: _kBlockSpacing));
      }
      children.add(_block(context, blocks[i], cardWidth, isDark));
    }

    return CustomScrollView(
      key: const PageStorageKey<String>('view-home'),
      controller: _scroll,
      scrollCacheExtent: const ScrollCacheExtent.pixels(640),
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: <Widget>[
        // iOS 原生下拉刷新：先让开状态栏，刷新控件与内容都从安全区下面开始，
        // 拉下来的转圈不会压在状态栏上。状态栏那段留白因此记在这里，内容
        // SliverPadding 只补标题那一截（[_kTitleInset]）。
        SliverPadding(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
          sliver: CupertinoSliverRefreshControl(
            onRefresh: _refreshBook,
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.only(
            top: _kTitleInset,
            bottom: _bottomInset(context),
          ),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, i) => children[i],
              childCount: children.length,
            ),
          ),
        ),
      ],
    );
  }

  /// 听书模式的「继续聆听」：历史里的书做成和热播榜一样的横滑方卡。
  Widget _bookHistorySection(
    BuildContext context,
    List<HistoryEntry> entries,
    double cardWidth,
    bool isDark,
  ) {
    final ts = MediaQuery.textScalerOf(context);
    final height =
        cardWidth +
        _kSquareTextGap +
        ts.scale(18) * 2 +
        ts.scale(18) +
        ts.scale(13) +
        4;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(
            MeiloSkin.pagePad,
            _kSectionPadV,
            MeiloSkin.pagePad,
            _kSectionPadV,
          ),
          child: Text(
            '继续聆听',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeiloType.style(
              size: 20,
              lineHeight: 22,
              weight: FontWeight.w700,
              tracking: _track(context, -0.45),
              color: MeiloSkin.text(isDark),
            ),
          ),
        ),
        SnapRow(
          scrollCacheExtent: _rowCache,
          height: height,
          step: cardWidth + _kCardSpacing,
          itemCount: entries.length,
          itemBuilder: (context, i) {
            final entry = entries[i];
            final cover = entry.cover.isNotEmpty
                ? entry.cover
                : (_state.book(entry.id)?.cover ?? '');
            final meta = BookMeta(
              id: entry.id,
              title: entry.title,
              artist: entry.artist,
              category: '',
              desc: '',
              episodesCount: entry.total,
            );
            return _SquareCard(
              book: meta,
              cover: cover,
              total: entry.total,
              width: cardWidth,
              isDark: isDark,
              onTap: widget.onOpenHistory != null
                  ? () => widget.onOpenHistory!(entry.id, entry.ep)
                  : () => widget.onOpenBook(entry.id),
              onLongPress: (ctx) => _showBookMenu(ctx, meta),
              isActive: _state.bookId == entry.id,
              playing: _state.playing,
            );
          },
        ),
      ],
    );
  }

  /// 板块清单。数据映射：每日推荐 = 热度前三，热播榜 = 紧接着的十二本，
  /// 单集专辑 = 只有一条音轨的专辑，题材 = 源站栏目。同一本书不在两块里重复。
  List<_HomeBlock> _blocks(HomeFeed feed) {
    final blocks = <_HomeBlock>[];
    final used = <String>{};

    final daily = feed.ranked.take(_kRecommendCount).toList(growable: false);
    if (daily.isNotEmpty) {
      used.addAll(daily.map((b) => b.id));
      // 首块的「标题」已经上移成问候语，这里不再给板块标题。
      blocks.add(_HomeBlock(title: null, kind: _BlockKind.daily, books: daily));
    }

    void addSquare(String title, Iterable<BookMeta> source) {
      final picked = source
          .where((b) => !used.contains(b.id))
          .take(_kRowLimit)
          .toList(growable: false);
      if (picked.length < _kMinGenreBooks) return;
      used.addAll(picked.map((b) => b.id));
      blocks.add(
        _HomeBlock(title: title, kind: _BlockKind.square, books: picked),
      );
    }

    addSquare('热播榜', feed.ranked.skip(_kRecommendCount));
    addSquare('单集专辑', feed.singles);
    for (final genre in _genres(feed)) {
      addSquare(genre.key, genre.value);
    }
    // 兜底：题材不够三排时用演播者补齐，标题直接写人名 —— 不编「演播者榜」
    // 这种源码里没有的名头。
    if (blocks.length < _kMinBlocks) {
      for (final entry in feed.artists.entries) {
        addSquare(entry.key, entry.value);
        if (blocks.length >= _kMinBlocks) break;
      }
    }
    return blocks;
  }

  Widget _block(
    BuildContext context,
    _HomeBlock block,
    double cardWidth,
    bool isDark,
  ) {
    final ts = MediaQuery.textScalerOf(context);
    final isDaily = block.kind == _BlockKind.daily;
    // 首块是 RecommendCard：宽 min(240, W − 16×2 − 36)，手机恒为 240；
    // 其余方卡沿用 Dimensions.kt:33-35 的 (W − 16 − 36) / 2 − 12。
    final viewport = MediaQuery.sizeOf(context).width;
    final itemWidth = isDaily
        ? math.min(
            _kRecommendWidth,
            math.max(1.0, viewport - MeiloSkin.pagePad * 2 - 36),
          )
        : cardWidth;
    // 方卡整行高：封面 + 8 + 标题两行 + 副标一行 + 播放量行；字被裁比留白难看，
    // 末尾多给 4dp 余量。首块定高 300（RecommendCardHeight）。
    final height = isDaily
        ? _kRecommendHeight
        : cardWidth +
              _kSquareTextGap +
              ts.scale(18) * 2 +
              ts.scale(18) +
              ts.scale(13) +
              4;
    final step = itemWidth + _kCardSpacing;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (block.title != null)
          Padding(
            // 板块标题：20sp Bold、行高继承 22（规格 §2.3）、padding 横 16 纵 12。
            padding: const EdgeInsets.fromLTRB(
              MeiloSkin.pagePad,
              _kSectionPadV,
              MeiloSkin.pagePad,
              _kSectionPadV,
            ),
            child: Text(
              block.title!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeiloType.style(
                size: 20,
                lineHeight: 22,
                weight: FontWeight.w700,
                tracking: _track(context, -0.45),
                color: MeiloSkin.text(isDark),
              ),
            ),
          ),
        SnapRow(
          scrollCacheExtent: _rowCache,
          height: height,
          step: step,
          itemCount: block.books.length,
          itemBuilder: (context, i) {
            final book = block.books[i];
            return isDaily
                ? _RecommendCard(
                    book: book,
                    cover: _coverOf(book.id),
                    width: itemWidth,
                    onTap: () => widget.onOpenBook(book.id),
                    onLongPress: (ctx) => _showBookMenu(ctx, book),
                  )
                : _SquareCard(
                    book: book,
                    cover: _coverOf(book.id),
                    total: _totalOf(book),
                    width: cardWidth,
                    isDark: isDark,
                    onTap: () => widget.onOpenBook(book.id),
                    onLongPress: (ctx) => _showBookMenu(ctx, book),
                    isActive: _state.bookId == book.id,
                    playing: _state.playing,
                  );
          },
        ),
      ],
    );
  }

  /// 加载态骨架。颜色 onSurface α0.12（HomeShimmer.kt:37）。
  ///
  /// 刻意不加扫光：Shimmer 是无限动画，会让整棵树每帧重绘，首屏还没有数据时
  /// 反而比静止更卡。
  Widget _skeleton(BuildContext context, bool isDark) {
    final color = MeiloSkin.text(isDark).withValues(alpha: 0.12);
    final ts = MediaQuery.textScalerOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final cardWidth = math.max(
      1.0,
      (width - MeiloSkin.pagePad - 36) / 2 - _kCardSpacing,
    );

    Widget bar(double w, double h, [double radius = 6]) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
      ),
    );

    // 标题骨架 80×20，padding 横 16 纵 12（HomeShimmer.kt:40-163）。
    Widget titleBar() => Padding(
      padding: const EdgeInsets.fromLTRB(
        MeiloSkin.pagePad,
        _kSectionPadV,
        MeiloSkin.pagePad,
        _kSectionPadV,
      ),
      child: bar(80, 20),
    );
    // 首块骨架与真卡同尺寸：加载完是「灰块变封面」，不会重新排一次版。
    final posterWidth = math.min(
      _kRecommendWidth,
      math.max(1.0, width - MeiloSkin.pagePad * 2 - 36),
    );

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.only(
        top: _topInset(context),
        bottom: _bottomInset(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 头部照常显示真标题与问候语：首屏没数据时它们不会闪成骨架再跳回来。
          _pageHeader(context, isDark),
          SizedBox(
            height: _kRecommendHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(
                horizontal: MeiloSkin.pagePad,
              ),
              itemCount: 3,
              separatorBuilder: (_, _) => const SizedBox(width: _kCardSpacing),
              itemBuilder: (context, i) =>
                  bar(posterWidth, _kRecommendHeight, _kRecommendRadius),
            ),
          ),
          for (var group = 0; group < 3; group++) ...<Widget>[
            titleBar(),
            SizedBox(
              height:
                  cardWidth +
                  _kSquareTextGap +
                  ts.scale(18) * 2 +
                  ts.scale(18) +
                  ts.scale(13) +
                  4,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(
                  horizontal: MeiloSkin.pagePad,
                ),
                itemCount: 4,
                separatorBuilder: (_, _) =>
                    const SizedBox(width: _kCardSpacing),
                itemBuilder: (context, i) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    bar(cardWidth, cardWidth, _kSquareRadius),
                    const SizedBox(height: _kSquareTextGap),
                    bar(cardWidth * 0.8, 14, 4),
                    const SizedBox(height: 6),
                    bar(cardWidth * 0.5, 14, 4),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 失败 / 空数据。源码这里什么都不画（HomeScreen.kt:266-268）只弹 Toast；
  /// 我们保留一句人话和一个重试 —— 听书是长内容，空屏比一句「没取到」更容易
  /// 让人以为 App 坏了。
  Widget _errorState(
    BuildContext context,
    bool isDark, {
    required String title,
    required String body,
    required VoidCallback onRetry,
  }) {
    final accent =
        SkinScope.maybeOf(context)?.accentFor(isDark) ??
        MeiloAccent.defaultSeed(isDark);
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.only(
        top: _topInset(context),
        bottom: _bottomInset(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // 没数据也照常显示标题与问候语：页面骨架不因一次失败而消失。
          _pageHeader(context, isDark),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: MeiloType.style(
                    size: 17,
                    lineHeight: 22,
                    weight: FontWeight.w600,
                    tracking: _track(context, -0.43),
                    color: MeiloSkin.text(isDark),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  body,
                  style: MeiloType.style(
                    size: 15,
                    lineHeight: 20,
                    tracking: _track(context, -0.23),
                    color: MeiloSkin.sub(isDark),
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: onRetry,
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    // 强调色是随主题走的（深色默认就是纯白），钉死白字会在深色
                    // 下变成白底白字 —— 按强调色亮度挑墨色/白色。
                    foregroundColor: MeiloAccent.content(accent),
                    minimumSize: const Size(0, MeiloSkin.controlHeight),
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    shape: const StadiumBorder(),
                    textStyle: MeiloType.style(
                      size: 15,
                      weight: FontWeight.w600,
                      tracking: _track(context, -0.23),
                    ),
                  ),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── 音乐模式 ────────────────────────────────────────────────────────────────

  Widget _musicPage(BuildContext context, bool isDark) {
    if (_feeds.isEmpty) {
      // 无内容的骨架/错误态没有滚动视图挂着 _musicScroll：先复位折叠状态，
      // 否则从滚到底的列表切进来，顶栏会永久卡在折叠态。
      _resetCollapse(true);
      return _musicFailed
          ? _musicError(context, isDark)
          : _musicSkeleton(context, isDark);
    }
    return _musicList(context, isDark);
  }

  Widget _musicError(BuildContext context, bool isDark) => _errorState(
    context,
    isDark,
    title: '未能加载今日推荐',
    body: '网络暂时不可用，请轻点重试。',
    onRetry: _retryMusic,
  );

  Widget _musicList(BuildContext context, bool isDark) {
    final width = MediaQuery.sizeOf(context).width;
    // 横滑卡宽沿用听书那排的算法：0.38×viewport，夹在 120–152。
    final cardWidth = (width * 0.38).clamp(120.0, 152.0).toDouble();
    // 只有一家来源时不加前缀：单平台用户看到的仍是「每日推荐」「为你精选」。
    final multi = _sources.enabled.length > 1;

    // 继续聆听 = 全部播放记录：网易云 / QQ / 酷狗 / 酷我 / B 站 / 有声书都算
    // （只要播放过就进），与音乐库「最近播放」同源。'wy:'/'qq:'/'kg:' 只是
    // 单集 rid 的前缀，别拿它判源。
    final history = _state.history.take(_kSongRows).toList(growable: false);

    final children = <Widget>[
      _pageHeader(context, isDark),
      _sourceBar(context, isDark),
    ];
    void add(Widget section) {
      // 板块之间 24dp，与听书模式同一套节奏。
      if (children.length > 2) {
        children.add(const SizedBox(height: _kBlockSpacing));
      }
      children.add(section);
    }

    /// 板块标题：单平台原样；多平台把来源写在前面（`QQ音乐 · 每日30首`）。
    ///
    /// 首页现在的排序承诺是「按来源顺序，把每一家的首页依次完整摆出来」，
    /// 所以标题必须让用户一眼看出这一段属于谁；源站自己的标题里已经带了
    /// 平台名时（极少）不再叠一遍。
    String platformTitle(String title, MusicPlatform platform) {
      if (!multi) return title;
      if (title.contains(platform.label)) return title;
      return '${platform.label} · $title';
    }

    // 只有进入横排预载范围的卡片才处理艺术家名、时长和点击回调。
    _SongRowData songAt(List<MusicSong> songs, int index) {
      final song = songs[index];
      return _SongRowData(
        title: song.name,
        subtitle: song.subtitleCompact,
        metric: song.lengthLabel,
        cover: song.cover,
        badge: song.source.label,
        bookId: song.toRemote().localId,
        onTap: () => _openSong(song, songs),
        onLongPress: (ctx) => _showSongMenu(ctx, song),
      );
    }

    /// 某个平台自己的推荐货架（QQ 音乐的「每日30首」「猜你想听」等）。
    ///
    /// **整段照原样出，一段都不跳过**：这些货架本来就是该平台首页的内容，
    /// 排序要的是「把每家首页依次完整拿出来」，不是拆碎混排之后再藏标题。
    /// 早先为了让拖动排序在顶部生效，把 QQ 的「每日30首」抽去混排、再用
    /// `skip` 把这一段的标题藏起来 —— 用户明确否掉了那个做法。
    void addSections(MusicPlatform platform) {
      final feed = _visibleFeeds[platform];
      if (feed == null || feed.sections.isEmpty) return;
      for (final section in feed.sections) {
        if (section.songs.isEmpty) continue;
        add(
          _songSection(
            context,
            isDark,
            platformTitle(section.title, platform),
            cardWidth,
            section.songs.length,
            (i) => songAt(section.songs, i),
          ),
        );
      }
    }

    /// 某个平台自己的「每日推荐 / 新歌」行。
    ///
    /// 只出这一家的歌（不再跨平台混排去重）：点一首开播时整行就是待播队列，
    /// 「查看全部」仍然走 [HomeView.onOpenDaily]，看的是**这一家**的完整列表。
    void addNews(MusicPlatform platform, List<MusicSong> songs) {
      add(
        _songSection(
          context,
          isDark,
          platformTitle('每日推荐', platform),
          cardWidth,
          songs.length,
          (i) => songAt(songs, i),
          onMore: widget.onOpenDaily == null
              ? null
              : () => widget.onOpenDaily!(songs),
        ),
      );
    }

    // Apple Music「为你精选」：**顺序表第一家**的编辑歌单用 SnapRow 一张一张
    // 吸附滑，底下带镜像倒影与快捷播放。其余平台用同尺寸的小卡（「热门歌单」），
    // 两套卡共用同一份间距与标题节奏，视觉上仍是同一排货架。
    //
    // Key 里带上平台 id：拖动账号顺序换掉第一家之后，这一排会重新挂载，
    // 横向滚动位置随新内容一起复位（否则会停在上一个平台的第 5 张卡上）。
    // 单平台时仍沿用旧的 'home-top-picks'（历史 Key，测试与无障碍都在读）。
    void addTopPicks(MusicPlatform platform, List<MusicPlaylist> playlists) {
      add(
        _musicSection(
          context,
          isDark,
          platformTitle('为你精选', platform),
          SnapRow(
            scrollCacheExtent: _rowCache,
            key: ValueKey<String>(
              multi ? 'home-top-picks-${platform.id}' : 'home-top-picks',
            ),
            height: _kTopPicksHeight,
            step: _kTopPicksWidth + _kCardSpacing,
            itemCount: playlists.length,
            itemBuilder: (context, i) => _TopPicksCard(
              playlist: playlists[i],
              isDark: isDark,
              index: i,
              onTap: () => _openPlaylist(playlists[i]),
              quickPlayTarget: _quickPlayTarget,
              onQuickPlay: () => _quickPlay(playlists[i]),
              onLongPress: (ctx) {
                final RenderBox? box = ctx.findRenderObject() as RenderBox?;
                if (box == null || !box.hasSize) return;
                showPlaylistContextMenu(
                  context: ctx,
                  dark: isDark,
                  anchorRect: box.localToGlobal(Offset.zero) & box.size,
                  playlist: playlists[i],
                  onOpen: () => _openPlaylist(playlists[i]),
                );
              },
            ),
          ),
        ),
      );
    }

    void addPlaylists(MusicPlatform platform, List<MusicPlaylist> playlists) {
      add(
        _musicSection(
          context,
          isDark,
          platformTitle('热门歌单', platform),
          SnapRow(
            scrollCacheExtent: _rowCache,
            height: _musicCardHeight(context, cardWidth),
            step: cardWidth + _kCardSpacing,
            itemCount: playlists.length,
            itemBuilder: (context, i) => _PlaylistCard(
              playlist: playlists[i],
              width: cardWidth,
              isDark: isDark,
              onTap: () => _openPlaylist(playlists[i]),
            ),
          ),
        ),
      );
    }

    if (history.isNotEmpty) {
      add(
        _songSection(
          context,
          isDark,
          '继续聆听',
          cardWidth,
          history.length,
          (i) {
            final entry = history[i];
            return _SongRowData(
              title: entry.title,
              subtitle: entry.artist,
              metric: _historyLength(entry),
              cover: entry.cover,
              onTap: widget.onOpenHistory != null
                  ? () => widget.onOpenHistory!(entry.id, entry.ep)
                  : () => widget.onOpenBook(entry.id),
              onLongPress: (context) {
                // 继续聆听同时也是音乐历史：能按歌长按排队/收藏。
                //
                // rid / id 必须取**真实**的那一份：只拿历史里的本地书 id 反解，
                // 排进队列的就是一曲假的（id: 0 + 空 rid → 播放器按平台现拼
                // `wy:0`，必然「源站没有可取的回目」）。库里还有这本书时，
                // 直接用这一集的 rid；历史自己带的 remoteId 是退路。
                final book = widget.state.book(entry.id);
                final ep = book?.at(entry.ep);
                final rid = (ep?.rid ?? '').isNotEmpty
                    ? ep!.rid
                    : entry.remoteId;
                final song = MusicSong(
                  id: _songIdOf(rid, entry.id),
                  name: entry.title,
                  artist: entry.artist,
                  cover: entry.cover,
                  seconds: ep?.duration ?? 0,
                  source:
                      MusicPlatform.tryOf(
                        RemoteBook.sourceOfLocalId(entry.id) ?? '',
                      ) ??
                      MusicPlatform.netease,
                  rid: rid,
                );
                _showSongMenu(context, song);
              },
            );
          },
        ),
      );
    }

    // ── 按来源顺序，逐平台完整输出首页 ──────────────────────────────────
    //
    // 排序的含义就是「把每一家的首页按顺序依次完整拿出来」：
    // 第 1 平台的推荐货架（QQ 登录态的「每日30首」「猜你想听」「大家都在听」）
    // → 它自己的每日推荐 → 它的歌单货架，然后才轮到第 2 家的整组内容。
    // 拖动账号顺序后，首屏看到的就是另一家的完整首页，而不是被拆碎再混排、
    // 还要靠藏标题来「假装」排序生效。
    var topPicksDone = false;
    for (final platform in _sources.enabled) {
      final feed = _visibleFeeds[platform];
      if (feed == null) continue;
      // ① 平台自己的货架：整段照原样出，一段都不跳过。
      addSections(platform);
      // ② 平台自己的每日推荐 / 新歌行（网易云、酷狗登录态、QQ 游客热歌）。
      if (feed.news.isNotEmpty) addNews(platform, feed.news);
      // ③ 平台的歌单货架：第一家沿用「为你精选」大卡，其余用「热门歌单」。
      final playlists = feed.playlists.take(_kRowLimit).toList(growable: false);
      if (playlists.isEmpty) continue;
      if (!topPicksDone) {
        topPicksDone = true;
        addTopPicks(platform, playlists);
      } else {
        addPlaylists(platform, playlists);
      }
    }

    if (_waitForTop && _feedsDeferred) {
      add(Center(
        child: TextButton(
          onPressed: () {
            if (Motion.reduced(context)) {
              _musicScroll.jumpTo(0);
            } else {
              _musicScroll.animateTo(0, duration: Motion.base, curve: Curves.easeOutCubic);
            }
          },
          child: const Text('有新推荐，回到顶部查看'),
        ),
      ));
    } else if (_musicLoading) {
      add(
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: MeiloSkin.pagePad,
            vertical: _kSectionPadV,
          ),
          child: Text(
            '正在取其余来源…',
            style: MeiloType.style(
              size: 13,
              lineHeight: 18,
              weight: FontWeight.w400,
              tracking: _track(context, 0),
              color: MeiloSkin.sub(isDark),
            ),
          ),
        ),
      );
    }

    return CustomScrollView(
      key: const PageStorageKey<String>('view-home-music'),
      controller: _scroll,
      scrollCacheExtent: const ScrollCacheExtent.pixels(640),
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: <Widget>[
        // iOS 原生下拉刷新：和听书模式同一枚控件，深色主题下不会再出现黑转圈。
        // 状态栏那段同样由这里让开，内容 SliverPadding 只补 [_kTitleInset]。
        SliverPadding(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
          sliver: CupertinoSliverRefreshControl(
            onRefresh: _refreshMusic,
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.only(
            top: _kTitleInset,
            bottom: _bottomInset(context),
          ),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, i) => children[i],
              childCount: children.length,
            ),
          ),
        ),
      ],
    );
  }

  /// 单曲排也是横滑方卡：首页的音乐内容只有卡，没有竖行（规格 §2.5）。
  Widget _songSection(
    BuildContext context,
    bool isDark,
    String title,
    double cardWidth,
    int count,
    _SongRowData Function(int) rowAt, {
    VoidCallback? onMore,
  }) {
    return _musicSection(
      context,
      isDark,
      title,
      SnapRow(
        scrollCacheExtent: _rowCache,
        height: _songCardHeight(context, cardWidth),
        step: cardWidth + _kCardSpacing,
        itemCount: count,
        itemBuilder: (context, i) {
          final row = rowAt(i);
          return _SongCard(
            data: row,
            width: cardWidth,
            isDark: isDark,
            isActive: isActiveMusicTrack(_state, bookId: row.bookId),
            playing: _state.playing,
          );
        },
      ),
      onMore: onMore,
    );
  }

  /// 板块 = 标题（20/22 Bold，padding 横 16 纵 12）+ 内容。听书那边的板块标题
  /// 也是这一套，两模式切换时标题不会跳字号。
  Widget _musicSection(
    BuildContext context,
    bool isDark,
    String title,
    Widget child, {
    VoidCallback? onMore,
  }) {
    final titleText = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: MeiloType.style(
        size: 20,
        lineHeight: 22,
        weight: FontWeight.w700,
        tracking: _track(context, -0.45),
        color: MeiloSkin.text(isDark),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(
            MeiloSkin.pagePad,
            _kSectionPadV,
            MeiloSkin.pagePad,
            _kSectionPadV,
          ),
          child: onMore == null
              ? titleText
              : Row(
                  children: <Widget>[
                    Expanded(child: titleText),
                    Pressable(
                      onTap: onMore,
                      builder: (context, pressed) => Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            '查看全部 ›',
                            style: MeiloType.footnote(_track(context, 0))
                                .copyWith(
                              color: MeiloSkin.musicBrandAccent(
                                context,
                                override: SkinScope.maybeOf(context)?.accent,
                              ).withValues(alpha: pressed ? 0.62 : 1.0),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
        child,
      ],
    );
  }

  /// 歌单卡高度 = 封面（宽即高）+ 8 + 标题两行 36 + 副标 18（PlaylistCard.kt）。
  /// 横滑行必须先知道高度，否则卡会被裁掉下半截。
  double _musicCardHeight(BuildContext context, double cardWidth) {
    final ts = MediaQuery.textScalerOf(context);
    return cardWidth + _kSquareTextGap + ts.scale(18) * 2 + ts.scale(18);
  }

  /// 单曲卡高度 = 封面（宽即高）+ 8 + 标题两行 36 + 副标 18 + 计量行 16。
  /// 最后那截同样要过 textScaler，否则 1.3× 时卡比内容矮，计量行被裁掉半行。
  double _songCardHeight(BuildContext context, double cardWidth) {
    final ts = MediaQuery.textScalerOf(context);
    return cardWidth +
        _kSquareTextGap +
        ts.scale(18) * 2 +
        ts.scale(18) +
        ts.scale(16);
  }

  /// 音乐模式骨架：沿用听书骨架的灰块色，形状换成「标题 + 横滑卡排」——
  /// 骨架和真内容同形，加载完才不会整屏跳一下。
  Widget _musicSkeleton(BuildContext context, bool isDark) {
    final color = MeiloSkin.text(isDark).withValues(alpha: 0.12);
    final width = MediaQuery.sizeOf(context).width;
    final cardWidth = (width * 0.38).clamp(120.0, 152.0).toDouble();
    final ts = MediaQuery.textScalerOf(context);

    Widget bar(double w, double h, [double radius = 6]) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
      ),
    );

    Widget card() => SizedBox(
      width: cardWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          bar(cardWidth, cardWidth, _kSquareRadius),
          const SizedBox(height: _kSquareTextGap),
          SizedBox(
            height: ts.scale(18) * 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                bar(cardWidth * 0.9, 13, 4),
                const SizedBox(height: 5),
                bar(cardWidth * 0.6, 13, 4),
              ],
            ),
          ),
          bar(cardWidth * 0.5, 13, 4),
        ],
      ),
    );

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.only(
        top: _topInset(context),
        bottom: _bottomInset(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 头部照常显示真标题与问候语，加载完不会跳一下。
          _pageHeader(context, isDark),
          for (var group = 0; group < 2; group++) ...<Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                MeiloSkin.pagePad,
                _kSectionPadV,
                MeiloSkin.pagePad,
                _kSectionPadV,
              ),
              child: bar(80, 20),
            ),
            SizedBox(
              height: _songCardHeight(context, cardWidth),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(
                  horizontal: MeiloSkin.pagePad,
                ),
                child: Row(
                  children: <Widget>[
                    for (var i = 0; i < 3; i++) ...<Widget>[
                      if (i > 0) const SizedBox(width: _kCardSpacing),
                      card(),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

enum _BlockKind { daily, square }

/// 首页所有卡片的按下态外壳：基于 [Pressable] 的手势竞技场，按下时轻微缩放
/// 并叠一层很淡的暗纱，松手/取消立刻还原。长按由各卡自己接管。
class _HomePressableCard extends StatelessWidget {
  const _HomePressableCard({
    required this.child,
    required this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final VoidCallback onTap;
  final void Function(BuildContext context)? onLongPress;

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    // 长按菜单的锚点用外层 context（Element 已挂载且有尺寸）。
    final cardContext = context;
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onLongPress!(cardContext);
            },
      builder: (context, pressed) => AnimatedScale(
        scale: pressed && !reduced ? 0.96 : 1.0,
        duration: Motion.of(context, const Duration(milliseconds: 120)),
        curve: Curves.easeOutCubic,
        child: Stack(
          children: <Widget>[
            child,
            if (pressed)
              Positioned.fill(
                child: IgnorePointer(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(_kSquareRadius),
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.08),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HomeBlock {
  const _HomeBlock({
    required this.title,
    required this.kind,
    required this.books,
  });

  /// 首块的标题是页头的问候语，所以这里可以没有标题。
  final String? title;
  final _BlockKind kind;
  final List<BookMeta> books;
}

/// 首页方卡（PlaylistCard.kt）：正方封面 + 标题两行 + 副标一行 + 播放量行。
/// 点击无水波纹、无缩放（clickable(indication = null, interactionSource = null)）。
class _SquareCard extends StatelessWidget {
  const _SquareCard({
    required this.book,
    required this.cover,
    required this.total,
    required this.width,
    required this.isDark,
    required this.onTap,
    this.onLongPress,
    this.isActive = false,
    this.playing = false,
  });

  final BookMeta book;
  final String cover;
  final int total;
  final double width;
  final bool isDark;
  final VoidCallback onTap;
  final void Function(BuildContext context)? onLongPress;
  final bool isActive;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final ts = MediaQuery.textScalerOf(context);
    // 标题与副标同为 13/18 Medium（PlaylistCard.kt:165-166）；13sp 的字距取源码
    // Footnote 档 −0.08。
    final titleStyle = MeiloType.style(
      size: 13,
      lineHeight: 18,
      weight: FontWeight.w500,
      tracking: _track(context, -0.08),
      color: MeiloSkin.text(isDark),
    );
    final metaStyle = MeiloType.style(
      size: 13,
      lineHeight: 18,
      weight: FontWeight.w500,
      tracking: _track(context, -0.08),
      color: MeiloSkin.sub(isDark),
    );
    // 播放量行：耳机 12dp + 2dp + 11sp Bold（PlaylistCard.kt:167）。
    final countStyle = MeiloType.style(
      size: 11,
      lineHeight: 13,
      weight: FontWeight.w700,
      tracking: _track(context, 0.06),
      color: MeiloSkin.sub(isDark),
      tabular: true,
    );

    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      label: '${book.title}，${book.artist}，$total 回',
      child: _HomePressableCard(
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              PlayingCoverOverlay(
                isActive: isActive,
                playing: playing,
                borderRadius: _kSquareRadius,
                child: _NetCover(url: cover, size: width, radius: _kSquareRadius),
              ),
              const SizedBox(height: _kSquareTextGap),
              SizedBox(
                height: ts.scale(18) * 2,
                child: Text(
                  book.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                ),
              ),
              SizedBox(
                height: ts.scale(18),
                child: Text(
                  book.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: metaStyle,
                ),
              ),
              SizedBox(
                height: ts.scale(13),
                child: Row(
                  children: <Widget>[
                    Icon(
                      AppIcons.headset,
                      size: 12,
                      color: MeiloSkin.sub(isDark),
                    ),
                    const SizedBox(width: 2),
                    Expanded(
                      child: Text(
                        total > 0 ? '$total 回' : '回数未知',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: countStyle,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 首页首块：MeiloX 的 RecommendCard（规格 §2.6）。
///
/// 一张 240×300 的竖卡：封面 240×240 贴顶，下面 60dp 是封面底边的镜像倒影
/// （饱和度 ×1.5 + 黑 α0.30），文字压在 120dp 的倒影 + 压暗带上。倒影不是装饰：
/// 少了它，方封面下面是 60dp 空带，整块看着像「图 + 标签栏」而不是一张卡。
class _RecommendCard extends StatelessWidget {
  const _RecommendCard({
    required this.book,
    required this.cover,
    required this.width,
    required this.onTap,
    this.onLongPress,
  });

  final BookMeta book;
  final String cover;
  final double width;
  final VoidCallback onTap;
  final void Function(BuildContext context)? onLongPress;

  @override
  Widget build(BuildContext context) {
    // 描述行取源站摘要，拿不到就用栏目名；两者都没有就不画这一行（不填占位）。
    final desc = book.desc.isNotEmpty ? book.desc : book.category;
    // 卡上文字一径取白：下沿永远压着倒影与压暗带，封面本身也可能是浅色。
    final descStyle = MeiloType.style(
      size: 14,
      lineHeight: 18,
      weight: FontWeight.w400,
      tracking: _track(context, -0.24),
      color: Colors.white.withValues(alpha: 0.8),
    );
    final titleStyle = MeiloType.style(
      size: 14,
      lineHeight: 20,
      weight: FontWeight.w600,
      tracking: _track(context, -0.24),
      color: Colors.white,
    );

    // 重卡片独立成一层重绘边界：横向行滚动时只移动已缓存的图层，
    // 不带着封面/倒影/压暗带一起重栅格化。
    return RepaintBoundary(
      child: Semantics(
        container: true,
        excludeSemantics: true,
        button: true,
        label: <String>[
          book.title,
          desc,
        ].where((part) => part.isNotEmpty).join(','),
        child: _HomePressableCard(
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox(
          width: width,
          height: _kRecommendHeight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_kRecommendRadius),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                // 兜底底色：图还没解码时卡不能透出页面白（background(DarkGray)，
                // RecommendCard.kt:95）。
                const ColoredBox(color: Color(0xFF444444)),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: _kRecommendCover,
                  child: _netImage(
                    context,
                    cover,
                    width,
                    height: _kRecommendCover,
                  ),
                ),
                if (cover.isNotEmpty) _reflection(context),
                // 黑 α0.30 在卡底 60dp 里由无到有：倒影层与封面下沿之间不留硬边。
                const Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: _kReflectLayer,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[Color(0x00000000), _kReflectInk],
                        stops: <double>[0, 0.5],
                      ),
                    ),
                  ),
                ),
                // 压暗带贴底 120dp：透明 → 黑 α0.38，字压在这层上；顺序必须在倒影
                // 之后（RecommendCard.kt:120-134、:141）。
                const Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: _kScrimHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[Color(0x00000000), _kScrimEnd],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: MeiloSkin.pagePad,
                  right: MeiloSkin.pagePad,
                  bottom: 14,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (desc.isNotEmpty)
                        Row(
                          children: <Widget>[
                            Icon(
                              AppIcons.sparkle,
                              size: 16,
                              color: Colors.white.withValues(alpha: 0.8),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                desc,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: descStyle,
                              ),
                            ),
                          ],
                        ),
                      Text(
                        book.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle,
                      ),
                    ],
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

  /// 倒影：贴底 60dp 的窗口里只画封面底部那段，再整窗上下翻。
  ///
  /// 等价于 Compose 的 scale(1f, -1f) 绕 y=240 翻（RecommendCard.kt:236）：
  /// 先把整张封面画进 60dp 高的窗口、把上沿推出窗口只留底部 60dp，再翻过来。
  Widget _reflection(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: _kReflectHeight,
      child: ClipRect(
        child: Transform.scale(
          scaleY: -1,
          alignment: Alignment.center,
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Positioned(
                left: 0,
                right: 0,
                top: -(_kRecommendCover - _kReflectHeight),
                height: _kRecommendCover,
                // 去掉 ColorFiltered 离屏 saveLayer：下方半透明黑渐隐已足够自然。
                child: _netImage(
                  context,
                  cover,
                  width,
                  height: _kRecommendCover,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 不带描边/投影的原生封面位图（描边由 _NetCover 自己拼）。
Widget _netImage(
  BuildContext context,
  String url,
  double size, {
  double? height,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final dpr = MediaQuery.devicePixelRatioOf(context);
  final tall = height ?? size;
  // 封面升 https 并按显示尺寸向图床要合适大小（coverRequestUrl 内部已含
  // secureImageUrl）。
  final String src = coverRequestUrl(
    url,
    px: (math.max(size, tall) * dpr).round(),
  );
  return SizedBox(
    width: size,
    height: tall,
    child: ColoredBox(
      // 占位底色（源码 surfaceVariant）。
      color: MeiloSkin.hairline(isDark),
      child: src.isEmpty
          ? const _CoverPlaceholder()
          : CachedNetworkImage(
              imageUrl: src,
              fit: BoxFit.cover,
              // 占位图叠在封面上方。与封面同时结束，避免默认的 1 秒淡出
              // 在快速滚过多排时留下许多仍在绘制的占位层。
              fadeInDuration: const Duration(milliseconds: 180),
              fadeOutDuration: const Duration(milliseconds: 180),
              // 网易云图床认 UA 不认 Referer（core/net_image.dart）。
              httpHeaders: imageHeadersFor(src),
              // 按显示尺寸解码，别按原始像素解码 —— 横滑时解码开销会顶到光栅线程。
              // 满铺卡比宽度高，按较长边解码才不会糊。
              memCacheWidth: (math.max(size, tall) * dpr).round(),
              // 不放转圈：CircularProgressIndicator 是无限动画，会让整行每帧重绘。
              placeholder: (_, _) => const _CoverPlaceholder(),
              errorWidget: (_, _, _) => const _CoverPlaceholder(),
            ),
    ),
  );
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 居中 MusicNote 32dp、onSurfaceVariant α0.5（PlaylistCard.kt 封面占位）。
    return Center(
      child: Icon(
        AppIcons.musicNote,
        size: 32,
        color: MeiloSkin.sub(isDark).withValues(alpha: 0.5),
      ),
    );
  }
}

/// 方封面 + 源码要求的 0.5dp #8E8E93 α0.35 外描边。
///
/// 不能直接用 common.dart 的 CoverArt：它自带 0.8dp 白描边和一层投影，在 MeiloX
/// 的方卡上会亮成一道边。
class _NetCover extends StatelessWidget {
  const _NetCover({
    required this.url,
    required this.size,
    required this.radius,
  });

  final String url;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: _netImage(context, url, size),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(width: 0.5, color: _kCoverStroke),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单曲卡的纯数据：音乐模式里「继续聆听」和「每日推荐」共用同一种卡。
class _SongRowData {
  const _SongRowData({
    required this.title,
    required this.subtitle,
    required this.metric,
    required this.cover,
    required this.onTap,
    this.badge,
    this.bookId,
    this.onLongPress,
  });

  final String title;
  final String subtitle;

  /// 底部计量行：单集取时长、专辑取回数；空串时整行不画。
  final String metric;
  final String cover;
  final VoidCallback onTap;

  /// 封面左下角的小平台牌（每日推荐混排时标「网易云 / QQ音乐 / 酷狗」）。
  final String? badge;

  /// 活跃播放指示（PlayingCoverOverlay）用的本地 bookId。
  final String? bookId;

  /// 长按弹出 iOS Context Menu。
  final void Function(BuildContext context)? onLongPress;
}

/// 封面左下角的小平台牌：混排类板块（每日推荐）标清这首来自哪一家。
class _PlatformBadge extends StatelessWidget {
  const _PlatformBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0x8C000000),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: MeiloType.style(
          size: 10,
          lineHeight: 13,
          weight: FontWeight.w600,
          tracking: 0,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// 单曲横滑方卡（规格 §2.5 的 PlaylistCard 形态）。
///
/// MeiloX 首页里**没有竖直单曲列表** —— 歌一律长在横滑卡里，竖行只出现在歌单
/// 内页。首页照搬竖行会让音乐模式和听书那边的横滑节奏整块断开。
class _SongCard extends StatelessWidget {
  const _SongCard({
    required this.data,
    required this.width,
    required this.isDark,
    this.isActive = false,
    this.playing = false,
  });

  final _SongRowData data;
  final double width;
  final bool isDark;
  final bool isActive;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final ts = MediaQuery.textScalerOf(context);
    final titleStyle = MeiloType.style(
      size: 13,
      lineHeight: 18,
      weight: FontWeight.w500,
      tracking: _track(context, -0.08),
      color: MeiloSkin.text(isDark),
    );
    final subStyle = MeiloType.style(
      size: 13,
      lineHeight: 18,
      tracking: _track(context, -0.08),
      color: MeiloSkin.sub(isDark),
    );
    final metricStyle = MeiloType.style(
      size: 11,
      lineHeight: 13,
      weight: FontWeight.w700,
      tracking: _track(context, 0.06),
      color: MeiloSkin.sub(isDark),
      tabular: true,
    );

    return Semantics(
      button: true,
      label: <String>[
        data.title,
        data.subtitle,
        data.metric,
      ].where((part) => part.isNotEmpty).join(','),
      child: _HomePressableCard(
        onTap: data.onTap,
        onLongPress: data.onLongPress,
        child: SizedBox(
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              PlayingCoverOverlay(
                isActive: isActive,
                playing: playing,
                borderRadius: _kSquareRadius,
                child: SizedBox(
                  width: width,
                  height: width,
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      _NetCover(
                        url: data.cover,
                        size: width,
                        radius: _kSquareRadius,
                      ),
                      if (data.badge != null && data.badge!.isNotEmpty)
                        Positioned(
                          left: 6,
                          bottom: 6,
                          child: _PlatformBadge(label: data.badge!),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: _kSquareTextGap),
              // 标题固定两行高：卡排里高度必须齐，否则横滑时底边一高一低。
              SizedBox(
                height: ts.scale(18) * 2,
                child: Text(
                  data.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                ),
              ),
              Text(
                data.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: subStyle,
              ),
              if (data.metric.isNotEmpty)
                // 计量行跟字号一起缩放，1.3× 下不再把 16dp 的行高挤出卡底。
                SizedBox(
                  height: ts.scale(16),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        AppIcons.headphones,
                        size: 12,
                        color: MeiloSkin.sub(isDark),
                      ),
                      const SizedBox(width: 2),
                      Expanded(
                        child: Text(
                          data.metric,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: metricStyle,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Apple Music 标志性的「Top Picks」纵向编辑大卡：1:1 封面在上，
/// 底部一段柔和渐隐的编辑说明区承载歌单名与简介。
class _TopPicksCard extends StatelessWidget {
  const _TopPicksCard({
    required this.playlist,
    required this.isDark,
    required this.onTap,
    required this.index,
    this.onLongPress,
    required this.quickPlayTarget,
    required this.onQuickPlay,
  });

  final MusicPlaylist playlist;
  final bool isDark;
  final VoidCallback onTap;
  final int index;
  final void Function(BuildContext context)? onLongPress;
  final ValueNotifier<MusicPlaylist?> quickPlayTarget;
  final VoidCallback onQuickPlay;

  @override
  Widget build(BuildContext context) {
    final desc = playlist.subtitle;
    // 倒影层直接顶到封面下沿：62 = 286 − 224。若按 60 的反射带铺，封面
    // （224）与倒影（226 起）之间会空出 2dp，底色从那条缝里透出来。
    const double reflectHeight = _kTopPicksHeight - _kTopPicksWidth;
    // 同 _RecommendCard：重卡片独立成一层重绘边界。
    return RepaintBoundary(
      child: Semantics(
        button: true,
        label: <String>[
          playlist.name,
          desc,
        ].where((s) => s.isNotEmpty).join('，'),
        child: _HomePressableCard(
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox(
          width: _kTopPicksWidth,
          height: _kTopPicksHeight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_kTopPicksRadius),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                // 封面还没落位时的底色：跟着皮肤的面色走，不再钉死一个炭灰
                // （浅色主题下那块 #2C2C2E 会从倒影缝隙里透出来）。
                ColoredBox(color: MeiloSkin.card(isDark)),
                // 1:1 封面贴顶。
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: _kTopPicksWidth,
                  child: _netImage(
                    context,
                    playlist.cover,
                    _kTopPicksWidth,
                  ),
                ),
                // 和 _RecommendCard 同款饱和镜像倒影：底部编辑区透出封面色。
                if (playlist.cover.isNotEmpty)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: reflectHeight,
                    child: ClipRect(
                      child: Transform.scale(
                        scaleY: -1,
                        alignment: Alignment.center,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: <Widget>[
                            Positioned(
                              left: 0,
                              right: 0,
                              // 让封面底边对齐倒影层底边：翻转后正好铺满 62dp。
                              top: -(_kTopPicksWidth - reflectHeight),
                              height: _kTopPicksWidth,
                              child: ColorFiltered(
                                colorFilter: _kSaturate15,
                                child: _netImage(
                                  context,
                                  playlist.cover,
                                  _kTopPicksWidth,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                // 柔和的顶部透明 → 深黑渐变压在倒影上，文字永远可读。
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: _kTopPicksHeight - _kTopPicksWidth + _kReflectHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[
                          const Color(0x00000000),
                          const Color(0xB3000000),
                          const Color(0xF2000000),
                        ],
                        stops: const <double>[0, 0.55, 1],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 14,
                  right: 56,
                  bottom: 12,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (desc.isNotEmpty)
                        Text(
                          desc,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeiloType.caption1(0).copyWith(
                            color: Colors.white.withValues(alpha: 0.75),
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        playlist.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MeiloType.headline(0)
                            .copyWith(color: Colors.white),
                      ),
                    ],
                  ),
                ),
                // 可见圆钮仍在原位，四周各加 6dp 透明点击区。
                Positioned(
                  right: 6,
                  bottom: 8,
                  child: Semantics(
                    button: true,
                    label: '播放${playlist.name}',
                    child: Pressable(
                      key: ValueKey<String>('top-picks-play-$index'),
                      onTap: onQuickPlay,
                      builder: (context, pressed) => Container(
                        margin: const EdgeInsets.all(6),
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withValues(
                            alpha: pressed ? 0.42 : 0.24,
                          ),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.45),
                            width: 0.5,
                          ),
                        ),
                        child: ValueListenableBuilder<MusicPlaylist?>(
                          valueListenable: quickPlayTarget,
                          builder: (_, target, _) => target == playlist
                              ? const CupertinoActivityIndicator(
                                  color: Colors.white,
                                  radius: 8,
                                )
                              : Icon(AppIcons.play, size: 17, color: Colors.white),
                        ),
                      ),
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
}

/// 歌单 / 榜单横滑卡：封面 8 圆角 + 0.5dp 描边 + 8 间距 + 13/18 标题两行
/// + 13/18 副标（PlaylistCard.kt:82-152）。
///
/// 副标用 MusicPlaylist.subtitle（「更新频率 · N 首」），与听书卡「演播者」同位。
class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({
    required this.playlist,
    required this.width,
    required this.isDark,
    required this.onTap,
  });

  final MusicPlaylist playlist;
  final double width;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ts = MediaQuery.textScalerOf(context);
    final titleStyle = MeiloType.style(
      size: 13,
      lineHeight: 18,
      weight: FontWeight.w500,
      tracking: _track(context, -0.08),
      color: MeiloSkin.text(isDark),
    );
    final subStyle = MeiloType.style(
      size: 13,
      lineHeight: 18,
      weight: FontWeight.w500,
      tracking: _track(context, -0.08),
      color: MeiloSkin.sub(isDark),
    );

    return Semantics(
      button: true,
      label: <String>[
        playlist.name,
        playlist.subtitle,
      ].where((part) => part.isNotEmpty).join('，'),
      child: _HomePressableCard(
        onTap: onTap,
        onLongPress: (ctx) {
          final RenderBox? box = ctx.findRenderObject() as RenderBox?;
          if (box == null || !box.hasSize) return;
          showPlaylistContextMenu(
            context: ctx,
            dark: isDark,
            anchorRect: box.localToGlobal(Offset.zero) & box.size,
            playlist: playlist,
            onOpen: onTap,
          );
        },
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _NetCover(
                url: playlist.cover,
                size: width,
                radius: _kSquareRadius,
              ),
              const SizedBox(height: _kSquareTextGap),
              SizedBox(
                height: ts.scale(18) * 2,
                child: Text(
                  playlist.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                ),
              ),
              Text(
                playlist.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: subStyle,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
