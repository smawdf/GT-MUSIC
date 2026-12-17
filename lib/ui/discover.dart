import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart' show HapticFeedback;

import '../account/account_platform.dart';
import '../account/account_store.dart';
import '../app_mode.dart';
import '../core/meilo_accent.dart';
import '../core/net_image.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../core/skin_controller.dart';
import '../echo_categories.dart';
import '../home_feed.dart';
import '../models.dart';
import '../music_feed.dart';
import '../music_platform.dart';
import '../state.dart';
import 'common.dart';
import 'music_source_sheet.dart';
import 'snap_row.dart';
import 'ios/app_icons.dart';
import 'ios/category_grid.dart';
import 'ios/context_menu.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';

/// 是否处于音乐模式。**不用 ModeScope.of**：它在没有 ModeScope 时返回「音乐」，
/// 而既有 UI 测试直接 pump 本页、不挂 scope，断言的全是听书内容；这里退回听书，
/// 真实 App 的默认模式仍由 ModeController 决定。
bool _musicMode(BuildContext context) =>
    ModeScope.maybeOf(context)?.isMusic ?? false;

/// 发现页：MeiloX 的杂志式推荐流。
///
/// 顺序回答「今天听什么」：题材胶囊 → 满宽主推 → 热播榜 → 单集专辑 → 题材行 →
/// 兜底。续播不在这页 —— 底部迷你播放条已经是全天候入口。
///
/// 内容区一律不透明：玻璃只允许出现在底栏、迷你播放条和播放页小圆按钮上
/// （见 docs/ui-design.md），所以这里所有卡片都是实色 + 实色描边。
///
/// 整页走 CustomScrollView + SliverList：版式只有六七个板块，一次建完换来
/// 滚动到任意板块都不必等待构建的顺滑感，也让「热播榜」这类板块文字始终在
/// 树上；最前面挂原生 CupertinoSliverRefreshControl 提供深浅两套都可见的
/// 下拉刷新。

// 大标题盒顶距安全区 74dp：实机比对 shots/meilox_discover.png 量到「发现」字形
// 顶在 204px（360dp 宽 × dpr 2 → 102dp），34sp 字形在 41dp 行框里上偏 4dp，
// 故盒顶 = 98dp = 安全区 24dp + 74dp。与 home.dart 同一口径。
const double _kTitleInset = 74;

// 标题盒底到首个板块 16dp：压到与卡片间距同一档，滚动交接更紧凑。
const double _kTitleToContent = 16;

// 板块节奏：块与块之间 16dp（= MeiloSkin.gapCard，与 iOS 分组卡的卡间距同数），
// 标题上下各 12dp。
const double _kBlockSpacing = MeiloSkin.gapCard;
const double _kSectionPadV = 12;

// 满宽卡比例 1.12（宽/高）取自 MeiloX FindMusicScreen.kt:270 的 banner：
// 比 16:9 高一点，正好容得下两行标题加一行副标。
const double _kHeroAspect = 1.12;

// 压暗到 α0.72（FindMusicScreen.kt:284）：实机封面普遍高饱和浅色，
// 不压到这个深度白字会糊。
const double _kHeroScrimAlpha = 0.72;

/// 满宽主推卡圆角：与听书主推卡同一档（Apple Music 大卡 18dp）。
const double _kFeatureRadius = 18;

/// 封面圆角档位：榜单横滑卡 10 / 歌单横滑与 2 列网格 12 / 满宽英雄卡 18。
const double _kRowCoverRadius = 10;
const double _kGridCoverRadius = 12;
const double _kHeroCoverRadius = 18;

const double _kChipHeight = 34;
const double _kChipPadH = 15;
const double _kChipGap = 8;

// 网格恒 2 列：3 列在 360dp 宽的机器上会把书名挤成竖排。
const int _kGridColumns = 2;
// 网格左右对称 16dp（页内距），列缝也是 16dp：对齐 iOS 分组卡的内距。
const double _kGridPadLeft = MeiloSkin.pagePad;
const double _kGridPadRight = MeiloSkin.pagePad;
const double _kGridRunSpacing = MeiloSkin.gapCard;
const double _kGridSpacing = MeiloSkin.gapCard;

// 横滑行沿用首页那套：contentPadding 16 / 卡间距 12。
const double _kRowPadH = 16;
const double _kRowGap = 12;

const int _kRowLimit = 12;
const int _kRankedLimit = 12;
const int _kChipLimit = 8;

// 主推卡压在 scrim 上的两级白字：MeiloSkin.text/sub 是按页面底色配的，
// 压在封面暗部上会发灰，所以这两级单独给（0.8 / 0.7 白）。
const Color _kOnScrimStrong = Color(0xCCFFFFFF);
const Color _kOnScrimWeak = Color(0xB3FFFFFF);

/// 音乐模式：每家热门歌单横滑最多取 12 张（跳过已上顶部主推的第 1 张），榜单取 8 个。
const int _kPlaylistRowLimit = 12;
const int _kToplistLimit = 8;

/// 发现页。
class DiscoverView extends StatefulWidget {
  final AppState state;

  /// 旧版「按书取色」入口。新皮肤统一走 [MeiloSkin]，这里只为不惊动主壳。
  final CoverPalette palette;

  final Future<void> Function(String bookId) onOpenBook;
  final VoidCallback onOpenLibrary;
  final VoidCallback? onOpenAll;
  final ValueChanged<String>? onOpenCategory;
  final ValueChanged<String>? onOpenArtist;

  /// 歌单 / 榜单点击：Shell 压一层 MusicPlaylistPage。留成可空是为了不惊动
  /// 既有 UI 测试（它们直接 pump 本页、不带这个参数），App 里 Shell 一定传。
  final ValueChanged<MusicPlaylist>? onOpenPlaylist;

  /// 仅供测试：直接灌入各平台的现成数据，跳过网络与缓存。
  /// 三平台分段渲染的顺序/标题靠它锁住，避免测试依赖真实接口。
  @visibleForTesting
  final Map<MusicPlatform, MusicFeed>? debugMusicFeeds;

  const DiscoverView({
    super.key,
    required this.state,
    required this.palette,
    required this.onOpenBook,
    required this.onOpenLibrary,
    this.onOpenAll,
    this.onOpenCategory,
    this.onOpenArtist,
    this.onOpenPlaylist,
    this.debugMusicFeeds,
  });

  @override
  State<DiscoverView> createState() => _DiscoverViewState();
}

class _DiscoverViewState extends State<DiscoverView> {
  /// 折叠进度只驱动顶栏这一小块；滚动本身绝不 setState 整页。
  /// 听书与音乐各用一套控制器，切模式不再互相污染滚动位置/折叠进度。
  final ScrollController _bookScroll = ScrollController();
  final ScrollController _musicScroll = ScrollController();
  final ValueNotifier<double> _bookCollapse = ValueNotifier<double>(0);
  final ValueNotifier<double> _musicCollapse = ValueNotifier<double>(0);

  /// _resetCollapse 可能在 build() 中被调用；复位必须推迟到帧后，同一帧内
  /// 每种模式只排一次 postFrameCallback，避免重复 jumpTo / 通知监听器。
  bool _resetBookCollapseScheduled = false;
  bool _resetMusicCollapseScheduled = false;

  /// 分类胶囊行的滚动控制器与每颗胶囊的 key。恢复上次分类 / 点新分类时把
  /// 选中项滚到 0.35 对齐位置，不让选中的题材藏在横滑行两端。
  final ScrollController _chipScroll = ScrollController();
  final List<GlobalKey> _chipKeys = List<GlobalKey>.generate(
    _kMusicCats.length,
    (_) => GlobalKey(),
  );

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
  void _onMusicScroll() => _syncCollapse(_musicScroll, _musicCollapse);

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

  HomeFeed? _feed;
  bool _failed = false;

  /// 音乐模式下每个来源一份「歌单 + 榜单」。键序没有意义，渲染顺序走
  /// [_sources].enabled（用户排的来源顺序）。MusicFeed 自带进程内缓存，
  /// 首页拉过这里就直接复用。
  final Map<MusicPlatform, MusicFeed> _musics = <MusicPlatform, MusicFeed>{};

  /// 取数失败的平台。一家挂了不该让整屏变错误页 —— 其余几家还有内容。
  final Set<MusicPlatform> _musicFailedOf = <MusicPlatform>{};

  /// 全部来源都没内容才算失败（错误页只在这时出现）。
  bool _musicFailed = false;

  /// 开着的来源 + 顺序。与首页共用同一套偏好（首页右上角「推荐来源」）。
  MusicSources _sources = MusicSources.defaults;

  /// 音系发现页当前选中的分类胶囊（对齐 MeiloX FindMusicScreen 的 CategorySelector）。
  /// 对三家都生效：网易云走 /api/playlist/list?cat=，QQ 走歌单广场 categoryId，
  /// 酷狗没有匿名分类口、按分类名检索歌单近似（见各 MusicClient.playlists）。
  String _musicTag = '全部';
  bool _musicLoading = false;

  /// 音乐取数代号。每次换分类/重试/刷新都自增，异步回来的旧结果发现代号变了
  /// 就丢弃 —— 否则连点两个分类时，先发的旧请求晚回来会把新分类的内容盖掉
  /// （表现为网易云是 A、QQ 是 B 的串台）。
  int _musicGen = 0;

  /// 当前在途批次正在拉取的平台集合；加载中途新开启未在该集合里的平台时，
  /// `_ensureMusic` 不再直接丢弃，而是递增代号补拉缺失平台。
  Set<MusicPlatform> _loadingPlatforms = const <MusicPlatform>{};

  /// 账号会话。各家的 cookie 决定取到的是不是「按这个账号」的推荐。
  /// prefs 一次读取，读不到就当全未登录。
  AccountBook _accounts = AccountBook.empty;
  bool _acctLoaded = false;
  late final Future<AccountBook> _acctReady = _loadAccounts();

  /// 某个音乐平台的 cookie。两套 id 不同（wy/qq/kg vs netease/qq/kugou），
  /// 走 [MusicPlatform.accountId] 映射，别直接拿 id 比。
  String? _cookieOf(MusicPlatform p) {
    final String? id = p.accountId;
    if (id == null) return null;
    final AccountPlatform? account = AccountPlatform.byId(id);
    return account == null ? null : _accounts.cookieOf(account);
  }

  @override
  void initState() {
    super.initState();
    _bindScroll();
    _feed = HomeFeed.cached;
    // 恢复上次选中的分类与来源偏好（切 Tab / 重启后首帧即对齐，不闪默认顺序）。
    _musicTag = widget.state.musicDiscoverCat;
    _sources = MusicSources.resolve(
      enabledIds: widget.state.homeRecEnabledIds,
      orderIds: widget.state.homeRecOrderIds,
    );
    // 书目不在 initState 里拉：默认模式是音乐，先请求书单是白跑一趟网络。
    // 账号要在网络之前读出来：音乐模式的第一次请求就该带上 MUSIC_U，
    // 否则先拿到一份游客推荐、再被登录态覆盖，首页会闪两遍。
    unawaited(_acctReady);
    // 来源偏好可能在首页被改（右上角「推荐来源」），也可能本页构建完才从
    // 磁盘读回来（Shell 的 _boot 是 fire-and-forget）。变了就重排 + 补拉。
    // 只听结构性变更：每 200ms 的进度 tick 不再把发现页整页重排 + 补拉。
    widget.state.structuralChanges.addListener(_syncSourcesFromState);
    final Map<MusicPlatform, MusicFeed>? injected = widget.debugMusicFeeds;
    if (injected != null) {
      _musics.addAll(injected);
      _acctLoaded = true;
    }
    // 恢复的分类可能在横滑行中段：等首帧布局完把选中胶囊对齐到位。
    if (_musicTag != '全部') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollSelectedChipIntoView(animate: false);
      });
    }
  }

  @override
  void dispose() {
    widget.state.structuralChanges.removeListener(_syncSourcesFromState);
    _unbindScroll();
    _bookScroll.dispose();
    _musicScroll.dispose();
    _chipScroll.dispose();
    _bookCollapse.dispose();
    _musicCollapse.dispose();
    super.dispose();
  }

  /// 把当前选中的分类胶囊滚到行内 0.35 处（略微偏左，右边留上下文）。
  void _scrollSelectedChipIntoView({bool animate = true}) {
    final int idx = _kMusicCats.indexOf(_musicTag);
    if (idx < 0) return;
    final BuildContext? ctx = _chipKeys[idx].currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.35,
      duration: animate
          ? Motion.of(context, const Duration(milliseconds: 260))
          : Duration.zero,
      curve: Curves.easeOutCubic,
    );
  }

  /// 来源设置一变就重排；只有真的变了才动作，播放进度更新不会连累本页。
  void _syncSourcesFromState() {
    final MusicSources next = MusicSources.resolve(
      enabledIds: widget.state.homeRecEnabledIds,
      orderIds: widget.state.homeRecOrderIds,
    );
    if (_sameSources(next, _sources)) return;
    _sources = next;
    if (!mounted) return;
    setState(() {
      _musics.removeWhere((platform, _) => !next.isOn(platform));
      _musicFailedOf.removeWhere((platform) => !next.isOn(platform));
      if (_musics.isNotEmpty) {
        _musicFailed = false;
      } else if (!_musicLoading &&
          _sources.enabled.every(_musicFailedOf.contains)) {
        _musicFailed = true;
      }
    });
    if (_musicMode(context)) _ensureMusic();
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
    // 模式是全局开关，可能在别的页面切过来，每次依赖变化都重新对一次。
    if (_musicMode(context)) {
      _ensureMusic();
      return;
    }
    if (_feed == null && !_failed) _load();
  }

  /// 命中缓存就直接用，不走异步 —— 切模式时不闪骨架。
  void _ensureMusic() {
    if (widget.debugMusicFeeds != null) return;
    _sources = MusicSources.resolve(
      enabledIds: widget.state.homeRecEnabledIds,
      orderIds: widget.state.homeRecOrderIds,
    );
    var missing = false;
    var hasUnrequested = false;
    final String? cat = _musicTag != '全部' ? _musicTag : null;
    for (final MusicPlatform p in _sources.enabled) {
      if (_musics.containsKey(p) || _musicFailedOf.contains(p)) continue;
      // 缓存必须按账号 + 分类取：换号之后还交出上一个人的推荐是最难解释的 bug，
      // 换分类却交出上一个分类的也是。
      if (_acctLoaded) {
        final MusicFeed? cached = MusicFeed.cachedOf(
          p,
          cookie: _cookieOf(p),
          cat: cat,
        );
        if (cached != null) {
          _musics[p] = cached;
          continue;
        }
      }
      missing = true;
      if (!_loadingPlatforms.contains(p)) {
        hasUnrequested = true;
      }
    }
    if (!missing) {
      if (_musics.isEmpty &&
          _sources.enabled.every(_musicFailedOf.contains) &&
          (!_musicFailed || _musicLoading) &&
          mounted) {
        setState(() {
          _musicLoading = false;
          _musicFailed = true;
        });
      }
      return;
    }
    if (_musicLoading && !hasUnrequested) return;
    _musicLoading = true;
    _musicFailed = false;
    unawaited(_loadMusic());
  }

  /// 切换分类：先换选中态（胶囊立刻跟手），再重取**所有来源**的歌单。
  ///
  /// 网易云走自己的 cat 口；QQ 走歌单广场的 categoryId；酷狗没有匿名分类口，
  /// 用分类名检索歌单做近似（见各 MusicClient.playlists）。切一次三家一起换。
  void _pickMusicCat(String name) {
    if (name == _musicTag) return;
    widget.state.markMusicDiscoverCat(name);
    setState(() {
      _musicTag = name;
      // **不清 _musics**：先把旧分类的内容留在屏上，等新的回来再整段替换。
      // 早先这里 clear 掉，三家重取期间整页只剩胶囊和「正在取其余来源…」，
      // 用户点一下分类会看到整屏先空几秒。
      _musicLoading = true;
    });
    _scrollSelectedChipIntoView(animate: true);
    _reloadForCat();
  }

  /// 换分类后的重取：**只换「歌单」一段**，news/toplists 与分类无关、沿用旧的。
  /// 各平台并发拉取；代号对不上（用户又点了别的分类）就把回来的结果整段丢掉，
  /// 避免串台。
  Future<void> _reloadForCat() async {
    final gen = ++_musicGen;
    _loadingPlatforms = _sources.enabled.toSet();
    await _acctReady;
    if (!mounted || gen != _musicGen) return;
    final cat = _musicTag != '全部' ? _musicTag : null;
    final List<MusicPlatform> platforms =
        List<MusicPlatform>.of(_sources.enabled);
    _loadingPlatforms = platforms.toSet();
    await Future.wait<void>(<Future<void>>[
      for (final platform in platforms)
        _reloadPlatformForCat(gen, platform, cat),
    ]);
    if (!mounted || gen != _musicGen) return;
    _loadingPlatforms = const <MusicPlatform>{};
    setState(() {
      _musicLoading = false;
      _musicFailed = _musics.isEmpty;
    });
  }

  /// 并发取数中的单平台分支。先查该分类缓存，未命中再打网；每条返回前都复核 [_musicGen]。
  Future<void> _reloadPlatformForCat(
    int gen,
    MusicPlatform platform,
    String? cat,
  ) async {
    final base = _musics[platform];
    final cookie = _cookieOf(platform);
    final MusicFeed? cached = MusicFeed.cachedOf(
      platform,
      cookie: cookie,
      cat: cat,
    );
    if (cached != null) {
      if (!mounted || gen != _musicGen || !_sources.isOn(platform)) return;
      setState(() {
        _musics[platform] = cached;
        _musicFailedOf.remove(platform);
      });
      return;
    }
    try {
      final MusicFeed feed = base == null
          ? await MusicFeed.load(platform: platform, cookie: cookie, cat: cat)
          : await MusicFeed.loadPlaylistsOnly(
              platform: platform,
              cookie: cookie,
              cat: cat,
              base: base,
            );
      if (!mounted || gen != _musicGen || !_sources.isOn(platform)) return;
      setState(() {
        _musics[platform] = feed;
        _musicFailedOf.remove(platform);
      });
    } catch (_) {
      if (!mounted || gen != _musicGen || !_sources.isOn(platform)) return;
      // 有旧内容就留着（别一次换分类失败就把这家抹掉）；没有才记失败。
      if (base == null) setState(() => _musicFailedOf.add(platform));
    }
  }

  /// 首次/重试取数：所有来源并发拉取（缓存命中同步上屏）；
  /// 每个异步返回点都复核 [_musicGen]，快切分类不会串台。
  ///
  /// [force] 给下拉刷新用：跳过「这家已经有内容就跳过」和进程内缓存两道短路，
  /// 无条件重打一遍网络，回来再把结果整份换上去（见 [_refreshMusic]）。
  /// [refreshAccounts] 为真时重新读取最新 [AccountStore]，确保登录后重试/刷新
  /// 立刻切换到账号个性化推荐。
  Future<void> _loadMusic({
    bool force = false,
    bool refreshAccounts = false,
  }) async {
    final gen = ++_musicGen;
    _loadingPlatforms = _sources.enabled.toSet();
    // 等账号读出来再发请求：这一次请求就是最终内容，不做「先游客后登录」两遍。
    if (refreshAccounts) {
      await _reloadAccounts();
    } else {
      await _acctReady;
    }
    if (!mounted || gen != _musicGen) return;
    final String? cat = _musicTag != '全部' ? _musicTag : null;
    final List<MusicPlatform> platforms =
        List<MusicPlatform>.of(_sources.enabled);
    _loadingPlatforms = platforms.toSet();
    await Future.wait<void>(<Future<void>>[
      for (final platform in platforms)
        _loadMusicPlatform(gen, platform, cat, force: force),
    ]);
    if (!mounted || gen != _musicGen) return;
    _loadingPlatforms = const <MusicPlatform>{};
    setState(() {
      _musicLoading = false;
      // 一家都没回来才算整页失败：其余几家还有内容就先看着。
      _musicFailed = _musics.isEmpty;
    });
  }

  /// 重新读一次本机账号会话（给重试 / 下拉刷新用，及时感知设置页的新登录态）。
  Future<AccountBook> _reloadAccounts() async {
    AccountBook book = AccountBook.empty;
    try {
      book = await const AccountStore().load();
    } catch (_) {
      book = AccountBook.empty;
    }
    if (!mounted) return book;
    _accounts = book;
    _acctLoaded = true;
    return book;
  }

  /// 并发取数中的单平台分支：缓存 → 网络 → 登录态过期再游客重试。
  Future<void> _loadMusicPlatform(
    int gen,
    MusicPlatform platform,
    String? cat, {
    bool force = false,
  }) async {
    // force（下拉刷新）时不能短路：旧内容本来就在 _musics 里，短路等于没刷新。
    if (!force &&
        (_musics.containsKey(platform) || _musicFailedOf.contains(platform))) {
      return;
    }
    final String? cookie = _cookieOf(platform);
    // 分类对各家都生效（网易云 cat / QQ categoryId / 酷狗按名检索）。
    // **必须先算 cat 再查缓存**：缓存键是「平台 + 账号 + 分类」。
    // force 时直接跳过缓存：这一趟要的就是网络上的新数据。
    final MusicFeed? cached = force
        ? null
        : MusicFeed.cachedOf(platform, cookie: cookie, cat: cat);
    if (cached != null) {
      if (!mounted || gen != _musicGen || !_sources.isOn(platform)) return;
      setState(() => _musics[platform] = cached);
      return;
    }
    try {
      MusicFeed feed = await MusicFeed.load(
        platform: platform,
        cookie: cookie,
        cat: cat,
      );
      // 登录态过期时接口仍然回 200，只是内容为空。退回游客口径再取一次。
      if (feed.isEmpty && cookie != null) {
        feed = await MusicFeed.load(
          platform: platform,
          cookie: null,
          cat: cat,
        );
      }
      if (!mounted || gen != _musicGen || !_sources.isOn(platform)) return;
      setState(() {
        if (feed.isEmpty) {
          // 强制刷新时这家原来就有内容（旧的一份还在 _musics 里）：留旧的，
          // 也不记「失败」—— 记了以后 _ensureMusic 会一直跳过这家。
          if (!_musics.containsKey(platform)) _musicFailedOf.add(platform);
        } else {
          _musics[platform] = feed;
        }
      });
    } catch (_) {
      if (!mounted || gen != _musicGen || !_sources.isOn(platform)) return;
      // 同上：屏上还有旧内容就别把它抹成错误态。
      if (_musics.containsKey(platform)) return;
      setState(() => _musicFailedOf.add(platform));
    }
  }

  /// 读账号会话。做完两件事：落到 state、按账号作废上一份游客缓存。
  Future<AccountBook> _loadAccounts() async {
    AccountBook book = AccountBook.empty;
    try {
      book = await const AccountStore().load();
    } catch (_) {
      book = AccountBook.empty;
    }
    if (!mounted) return book;
    setState(() {
      _accounts = book;
      _acctLoaded = true;
    });
    // 登录前可能已经缓存过一份游客推荐：哪家登录了却没有带 cookie 的缓存，
    // 就把缓存整体作废、音乐模式当场重取（缓存键里有 cookie，本来分开存）。
    var stale = false;
    for (final MusicPlatform p in _sources.enabled) {
      if (!_musics.containsKey(p)) continue;
      final String? id = p.accountId;
      if (id == null) continue;
      final AccountPlatform? account = AccountPlatform.byId(id);
      if (account == null) continue;
      if (book.isLoggedIn(account) &&
          MusicFeed.cachedOf(p, cookie: _cookieOf(p)) == null) {
        stale = true;
        break;
      }
    }
    if (stale) {
      MusicFeed.clearCache();
      if (!mounted) return book;
      setState(() {
        _musics.clear();
        _musicFailedOf.clear();
        _musicFailed = false;
      });
      if (_musicMode(context)) _ensureMusic();
    }
    return book;
  }

  /// 重试要清缓存：上一轮可能只成功了一半，不清就一直拿到同一份残缺结果。
  void _retryMusic() {
    MusicFeed.clearCache();
    setState(() {
      _musics.clear();
      _musicFailedOf.clear();
      _musicFailed = false;
      _musicLoading = true;
    });
    unawaited(_loadMusic(refreshAccounts: true));
  }

  /// 下拉刷新（音乐模式）：清缓存 → 重读最新账号 → 强制重取三家（保留当前分类）。
  Future<void> _refreshMusic() async {
    MusicFeed.clearCache();
    // **不再清 _musics**。清空会让 AnimatedSwitcher 把整棵列表换成骨架，而
    // CupertinoSliverRefreshControl 就在那棵树里 —— 手指还按着，转轮连同列表
    // 一起被拆掉，屏上还会闪一帧骨架。改成 force 覆盖刷新：新数据回来之前
    // 旧歌单继续挂在屏上，成功后由 _loadMusicPlatform 按平台整份替换。
    await _loadMusic(force: true, refreshAccounts: true);
  }

  /// 下拉刷新（听书模式）：清缓存后重取书目。
  Future<void> _refreshBook() async {
    HomeFeed.invalidate();
    // 同理不清 _feed：置 null 会卸载整棵列表（含刷新控件本身），下拉到一半
    // 转轮就消失了。旧内容留着，_load 拿到新书目后再整体替换。
    await _load();
  }

  /// 点歌先把歌拼成一张单集专辑塞进内存库，再走 Shell 的开播链路；写法与
  /// search.dart / music_playlist.dart 逐字一致。
  void _openPlaylist(MusicPlaylist playlist) =>
      widget.onOpenPlaylist?.call(playlist);

  /// 歌单卡长按：与首页共用同一套 Apple Music Context Menu。
  void _longPressPlaylist(
    BuildContext context,
    bool dark,
    MusicPlaylist playlist,
  ) {
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    showPlaylistContextMenu(
      context: context,
      dark: dark,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      playlist: playlist,
      onOpen: () => _openPlaylist(playlist),
    );
  }

  Future<void> _load() async {
    try {
      final HomeFeed feed = await HomeFeed.load();
      if (!mounted) return;
      setState(() {
        _feed = feed;
        _failed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed = true;
      });
    }
  }

  void _retry() {
    setState(() {
      _failed = false;
    });
    HomeFeed.invalidate();
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final Widget body;
    final bool music = _musicMode(context);
    if (music) {
      final Widget phaseBody = _musicPage(context, dark);
      // 骨架 / 内容 / 错误之间淡入淡出；key 只随阶段变化，滚动与播放状态更新
      // 不会重建整棵子树。
      final String phase = _musics.isEmpty
          ? (_musicFailed ? 'music-error' : 'music-skeleton')
          : 'music-content';
      body = AnimatedSwitcher(
        duration: Motion.of(context, const Duration(milliseconds: 220)),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: KeyedSubtree(
          key: ValueKey<String>('discover-$phase'),
          child: phaseBody,
        ),
      );
    } else {
      final HomeFeed? feed = _feed;
      final Widget phaseBody;
      if (feed == null) {
        _resetCollapse(false);
        phaseBody =
            _failed ? _failedState(context, dark) : _skeleton(context, dark);
      } else {
        phaseBody = _scrollable(context, dark, feed);
      }
      final String phase = feed == null
          ? (_failed ? 'book-error' : 'book-skeleton')
          : 'book-content';
      body = AnimatedSwitcher(
        duration: Motion.of(context, const Duration(milliseconds: 220)),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: KeyedSubtree(
          key: ValueKey<String>('discover-$phase'),
          child: phaseBody,
        ),
      );
    }
    // 下拉刷新走原生 CupertinoSliverRefreshControl（见 _scrollable /
    // _musicScrollable），不再用 Material 的 RefreshIndicator —— 深色模式下
    // 后者是 black-on-black，滑动时指示器根本看不见。
    return Stack(
      children: <Widget>[
        RepaintBoundary(child: body),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: ValueListenableBuilder<double>(
            valueListenable: _collapse,
            builder: (context, p, _) => IosTopBar(
              key: const ValueKey<String>('discover-top-bar'),
              progress: p,
              title: '发现',
              // 本页顶栏是自绘的一层 Stack（没有外层 AppBar 替它垫状态栏）：
              // 不置这一位，状态栏那几十 dp 是空的，滚动时卡片会从时间/电量
              // 底下穿过去。置真后底衬一直铺到 y=0，内部那行标题下移安全区。
              includeStatusBar: true,
              // 底色显式取「页面顶部」那一档：默认值虽然也是它，但这里写出来
              // 是为了跟下面滚动内容的底色同一个来源，换皮肤时不会两边分家。
              backgroundColor: MeiloSkin.pageTop(dark),
            ),
          ),
        ),
      ],
    );
  }

  Widget _scrollable(BuildContext context, bool dark, HomeFeed feed) {
    final double width = MediaQuery.sizeOf(context).width;
    return RepaintBoundary(
      child: CustomScrollView(
      key: const PageStorageKey<String>('view-discover'),
      controller: _scroll,
      scrollCacheExtent: const ScrollCacheExtent.pixels(640),
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: <Widget>[
        // 原生 iOS 下拉刷新：深色模式下是白转轮，浅色模式下是灰转轮。
        SliverPadding(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
          sliver: CupertinoSliverRefreshControl(onRefresh: _refreshBook),
        ),
        SliverPadding(
          padding: EdgeInsets.only(
            top: _kTitleInset,
            bottom:
                calculateBottomInset(
                  context,
                  hasActiveTrack: widget.state.hasActiveTrack,
                  measured: widget.state.bottomClusterHeight,
                ) +
                24,
          ),
          sliver: SliverList(
            // 每个板块都是 SliverList 的**独立 child**：RenderSliverList 只会
            // 布局/绘制视口内（含缓存区）的板块，滚出屏幕的区块直接回收。
            // 之前整页塞在一个 Column 里，等于一次性布局全部内容，长页面滚动
            // 每帧都要为整棵树算几何（Issue #2 的发现页卡顿）。
            delegate: SliverChildListDelegate(<Widget>[
              // 大标题留在滚动流里：它跟着内容一起走，滚动时平滑淡出。
              _largeTitle(context, dark),
              const SizedBox(height: _kTitleToContent),
              ..._sections(context, dark, feed, width),
            ]),
          ),
        ),
      ],
      ),
    );
  }

  /// 内容分支（CustomScrollView）的状态栏留白挂在刷新控件外层的 SliverPadding
  /// 上，大标题那一层 SliverPadding 只剩 [_kTitleInset]；骨架与失败态是普通
  /// ListView/SingleChildScrollView，没有刷新控件也没有 sliver 分层，所以由
  /// 这里把状态栏一并算进去 —— 两个分支加起来的总落点相同，骨架 / 内容 /
  /// 失败三态互相切换时大标题不会上下跳。
  double _topInset(BuildContext context) =>
      MediaQuery.paddingOf(context).top + _kTitleInset;

  /// 大标题字面 34/41 w700（MeiloX FindMusicScreen.kt:110 的 largeTitle）。
  /// 骨架态直接复用这套字面，避免两处各写一遍字号。
  TextStyle _largeTitleStyle(BuildContext context, bool dark) =>
      MeiloType.largeTitle(_track(context, 0.40))
          .copyWith(color: MeiloSkin.text(dark));

  /// 大标题：开屏完全显示，滚动时按折叠进度淡出，平滑交接给 IosTopBar。
  ///
  /// 顶栏只有标题：内容模式开关已收进设置页（目录页「内容模式」卡）。
  /// 音乐模式下右侧挂来源药丸 + 可选转轮，不再单独占一行「推荐来源」，
  /// 首屏立刻多出一截主推卡空间。
  Widget _largeTitle(BuildContext context, bool dark) =>
      ValueListenableBuilder<double>(
        valueListenable: _collapse,
        builder: (BuildContext context, double p, Widget? child) => Opacity(
          key: const ValueKey<String>('discover-large-title'),
          opacity: (1.0 - p * 1.45).clamp(0.0, 1.0),
          child: child,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Text('发现', style: _largeTitleStyle(context, dark)),
              if (_musicMode(context) && _sources.enabled.isNotEmpty) ...<Widget>[
                const Spacer(),
                if (_musicLoading)
                  const CupertinoActivityIndicator(
                    key: ValueKey<String>('discover-cat-loading'),
                    radius: 7,
                  ),
                const SizedBox(width: 8),
                SourcePill(
                  key: const ValueKey<String>('discover-header-source-pill'),
                  label: _sources.chipLabel,
                  dark: dark,
                  onTap: _openSourceSheet,
                ),
              ],
            ],
          ),
        ),
      );

  /// 六段式动线。第一段是主推，它自带左右留白，不计入板块间距。
  List<Widget> _sections(
    BuildContext context,
    bool dark,
    HomeFeed feed,
    double width,
  ) {
    final List<BookMeta> heroPool = feed.ranked.isNotEmpty
        ? feed.ranked
        : feed.singles;
    final BookMeta? hero = heroPool.isEmpty ? null : heroPool.first;

    final Map<String, List<BookMeta>> genres = _genres(feed);
    final List<String> chips = <String>[
      ...genres.keys.take(_kChipLimit),
      ...feed.keywords.where((String k) => !genres.containsKey(k)).take(2),
    ];
    final List<BookMeta> ranked = feed.ranked
        .where((BookMeta b) => b.id != hero?.id)
        .take(_kRankedLimit)
        .toList();

    final List<Widget> rows = <Widget>[];
    void add(Widget w) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: _kBlockSpacing));
      rows.add(w);
    }

    // 胶囊排在主推之上：原版截图 shots/meilox_discover.png 里胶囊顶在 347px、
    // 主推顶在 451px，先让人选题材，再给一张满宽横图。
    if (chips.isNotEmpty) add(_chipRow(context, dark, chips));
    if (hero != null) {
      add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
          child: _heroCard(context, dark, hero, width - MeiloSkin.pagePad * 2),
        ),
      );
    }
    if (ranked.isNotEmpty) add(_rankedGrid(context, dark, ranked, width));
    if (feed.singles.isNotEmpty) {
      add(_row(context, dark, '单集专辑', feed.singles.take(_kRowLimit).toList()));
    }
    for (final MapEntry<String, List<BookMeta>> e in genres.entries) {
      if (e.value.length < 3) continue;
      add(_row(context, dark, e.key, e.value.take(_kRowLimit).toList()));
    }
    if (ranked.isEmpty && feed.ranked.isNotEmpty) {
      add(_row(context, dark, '猜你喜欢', feed.ranked.take(_kRowLimit).toList()));
    }
    if (rows.isEmpty) add(_emptyState(context, dark));
    return rows;
  }

  // ---- 主推 -------------------------------------------------------------

  Widget _heroCard(
    BuildContext context,
    bool dark,
    BookMeta book,
    double width,
  ) {
    final Widget card = ClipRRect(
      borderRadius: const BorderRadius.all(
        Radius.circular(_kHeroCoverRadius),
      ),
      child: AspectRatio(
        aspectRatio: _kHeroAspect,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            PlayingCoverOverlay(
              isActive: widget.state.bookId == book.id,
              playing: widget.state.playing,
              borderRadius: _kHeroCoverRadius,
              child: _cover(context, HomeFeed.coverOf(book.id), width: width),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    const Color(0x00000000),
                    Color.fromRGBO(0, 0, 0, _kHeroScrimAlpha),
                  ],
                  // 上半部完全不遮，封面主体留给眼睛；下半部压够深兜住白字。
                  stops: const <double>[0.34, 1],
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 14,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        // 先报演播者：听书选书先认人再认书名。
                        Text(
                          book.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeiloType.footnote(_track(context, -0.08))
                              .copyWith(color: _kOnScrimStrong),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          book.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MeiloType.title2(_track(context, 0.26))
                              .copyWith(color: Colors.white),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          book.lengthLabel,
                          style: MeiloType.caption1(_track(context, 0))
                              .copyWith(color: _kOnScrimWeak),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  const _PlayDot(size: MeiloSkin.iconButton),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return Semantics(
      button: true,
      label: '${book.title}，${book.artist}，${book.lengthLabel}',
      child: AppleCardPressable(
        borderRadius: _kHeroCoverRadius,
        onTap: () => widget.onOpenBook(book.id),
        onLongPress: () {
          HapticFeedback.selectionClick();
          _longPressBook(context, dark, book);
        },
        child: card,
      ),
    );
  }

  /// 听书卡长按：立即播放 / 收藏或取消收藏，走同一套 iOS Context Menu。
  Future<void> _longPressBook(
    BuildContext context,
    bool dark,
    BookMeta book,
  ) async {
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final bool saved = widget.state.favs.contains(book.id);
    await showIosContextMenu(
      context: context,
      dark: dark,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      preview: IosContextPreviewCard(
        dark: dark,
        coverUrl: HomeFeed.coverOf(book.id) ?? '',
        title: book.title,
        subtitle: book.artist,
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: '立即播放',
          icon: AppIcons.play,
          onTap: () => widget.onOpenBook(book.id),
        ),
        IosContextAction(
          label: saved ? '取消收藏' : '收藏',
          icon: saved ? AppIcons.heartFilled : AppIcons.heartOutline,
          onTap: () => widget.state.toggleFavOf(
            book.id,
            // 未入库的推荐卡：书目一并存进快照，收藏页才画得出来。
            meta: AppState.favMetaFrom(
              book,
              cover: HomeFeed.coverOf(book.id) ?? '',
            ),
          ),
        ),
      ],
    );
  }

  // ---- 题材胶囊 ---------------------------------------------------------

  Widget _chipRow(BuildContext context, bool dark, List<String> names) {
    return SizedBox(
      height: _kChipHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
        // 第 0 颗是常亮的「全部」：MeiloX 的胶囊行是「一个已选中的筛选项 + 若干
        // 可切换项」（FindMusicScreen），少了这颗满行空心胶囊，行首会空出一段
        // 没有视觉锚点的留白。我们这里胶囊是入口不是筛选态，所以它不可点。
        itemCount: names.length + 1,
        separatorBuilder: (BuildContext context, int i) =>
            const SizedBox(width: _kChipGap),
        itemBuilder: (BuildContext context, int i) => i == 0
            ? _chip(context, dark, '全部', selected: true)
            : _chip(context, dark, names[i - 1]),
      ),
    );
  }

  Widget _chip(
    BuildContext context,
    bool dark,
    String name, {
    bool selected = false,
    Color? selectedFill,
    VoidCallback? onPick,
  }) {
    final ValueChanged<String>? open = widget.onOpenCategory;
    final VoidCallback? onTap =
        onPick ?? (selected || open == null ? null : () => open(name));
    // 听书分支：选中态用「墨色底 + 纸色字」而不是强调色 —— 胶囊是导航，
    // 染色会跟播放页的封面取色抢注意力。
    // 音乐分支（selectedFill 非空）：照 MeiloX 的 CategorySelector 走强调色底，
    // 但文字色由 MeiloAccent.content 选黑/白 —— 任何自定义强调色都保证 ≥4.5:1。
    final Color fill = selected
        ? (selectedFill ?? MeiloSkin.text(dark))
        : MeiloSkin.card(dark);
    final Color border = selected ? fill : MeiloSkin.hairline(dark);
    final Color ink = selected
        ? (selectedFill == null
              ? MeiloSkin.plainPage(dark)
              : MeiloAccent.content(fill))
        : MeiloSkin.text(dark);
    return Semantics(
      button: !selected,
      label: name,
      child: Pressable(
        onTap: onTap,
        builder: (BuildContext context, bool pressed) => AnimatedScale(
          scale: pressed && !Motion.reduced(context) ? 0.95 : 1.0,
          duration: Motion.of(context, const Duration(milliseconds: 180)),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: Motion.of(context, const Duration(milliseconds: 180)),
            curve: Curves.easeOutCubic,
            height: _kChipHeight,
            padding: const EdgeInsets.symmetric(horizontal: _kChipPadH),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
              border: Border.all(color: border, width: 0.5),
            ),
            child: Text(
              name,
              maxLines: 1,
              // 15/20 行高 + 34dp 定高：纵向余量由行高本身吃掉，不再叠 padding。
              style: MeiloType.subheadline(_track(context, -0.24))
                  .copyWith(fontWeight: FontWeight.w600, color: ink),
            ),
          ),
        ),
      ),
    );
  }

  // ---- 热播榜网格 -------------------------------------------------------

  Widget _rankedGrid(
    BuildContext context,
    bool dark,
    List<BookMeta> books,
    double width,
  ) {
    // 列缝只扣一次：两列的左内距已经算在 Row 的 Padding 里，扣两次会让整行
    // 右沿空出 16dp。
    final double cellW =
        (width - _kGridPadLeft - _kGridPadRight - _kGridSpacing) /
        _kGridColumns;
    final int rows = (books.length / _kGridColumns).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _sectionTitle(
          context,
          dark,
          '热播榜',
          widget.onOpenAll == null ? null : () => widget.onOpenAll!(),
        ),
        for (int r = 0; r < rows; r++)
          Padding(
            padding: EdgeInsets.only(
              left: _kGridPadLeft,
              right: _kGridPadRight,
              top: r == 0 ? 0 : _kGridRunSpacing,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (int c = 0; c < _kGridColumns; c++)
                  Padding(
                    padding: EdgeInsets.only(left: c == 0 ? 0 : _kGridSpacing),
                    child: SizedBox(
                      width: cellW,
                      child: r * _kGridColumns + c < books.length
                          ? _gridCell(
                              context,
                              dark,
                              books[r * _kGridColumns + c],
                              cellW,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _gridCell(
    BuildContext context,
    bool dark,
    BookMeta book,
    double cellW,
  ) {
    return Semantics(
      button: true,
      label: '${book.title}，${book.artist}，${book.lengthLabel}',
      child: AppleCardPressable(
        borderRadius: _kGridCoverRadius,
        onTap: () => widget.onOpenBook(book.id),
        onLongPress: () => _longPressBook(context, dark, book),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AspectRatio(
              aspectRatio: 1,
              child: PlayingCoverOverlay(
                isActive: widget.state.bookId == book.id,
                playing: widget.state.playing,
                borderRadius: _kGridCoverRadius,
                child: _cover(
                  context,
                  HomeFeed.coverOf(book.id),
                  radius: _kGridCoverRadius,
                  width: cellW,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              book.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _cardTitleStyle(context, dark),
            ),
            const SizedBox(height: 2),
            Text(
              // 这一行是测试契约（'演播者 · N 回'），别拆成两个 Text。
              '${book.artist} · ${book.lengthLabel}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _cardSubStyle(context, dark),
            ),
          ],
        ),
      ),
    );
  }

  // ---- 横滑行 -----------------------------------------------------------

  Widget _row(
    BuildContext context,
    bool dark,
    String title,
    List<BookMeta> books,
  ) {
    final double w = (MediaQuery.sizeOf(context).width * 0.38)
        .clamp(120.0, 152.0)
        .toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _sectionTitle(context, dark, title, null),
        // 卡高 = 封面 + 8 + 两行标题预留 + 2 + 副标；定高让横滑不会因为书名
        // 行数不同而上下跳。SnapRow 让松手后吸附到整卡位（封面不再露半张）。
        SnapRow(
          height: w + 8 + _titleReserve(context) + 2 + _subLineHeight(context),
          step: w + _kRowGap,
          padding: const EdgeInsets.symmetric(horizontal: _kRowPadH),
          spacing: _kRowGap,
          itemCount: books.length,
          itemBuilder: (BuildContext context, int i) =>
              _rowCard(context, dark, books[i], w),
        ),
      ],
    );
  }

  Widget _rowCard(BuildContext context, bool dark, BookMeta book, double w) {
    return Semantics(
      button: true,
      label: '${book.title}，${book.artist}，${book.lengthLabel}',
      child: AppleCardPressable(
        borderRadius: _kRowCoverRadius,
        onTap: () => widget.onOpenBook(book.id),
        onLongPress: () => _longPressBook(context, dark, book),
        child: SizedBox(
          width: w,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AspectRatio(
                aspectRatio: 1,
                child: PlayingCoverOverlay(
                  isActive: widget.state.bookId == book.id,
                  playing: widget.state.playing,
                  borderRadius: _kRowCoverRadius,
                  child: _cover(
                    context,
                    HomeFeed.coverOf(book.id),
                    radius: _kRowCoverRadius,
                    width: w,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: _titleReserve(context),
                child: Text(
                  book.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _cardTitleStyle(context, dark),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                book.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _cardSubStyle(context, dark),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- 小件 -------------------------------------------------------------

  /// 文字样式换算成实际像素高度：行高存在 style.height 里（倍率），
  /// 乘上字号才是行框，别再在版式里写死 20 / 18。
  double _lineExtent(BuildContext context, TextStyle style) =>
      MediaQuery.textScalerOf(context)
          .scale((style.fontSize ?? 0) * (style.height ?? 1));

  /// 两行卡标题的预留高度。
  double _titleReserve(BuildContext context) =>
      _lineExtent(context, MeiloType.subheadline(_track(context, 0))) * 2;

  /// 副标一行的高度（横滑行定高用）。
  double _subLineHeight(BuildContext context) =>
      _lineExtent(context, MeiloType.footnote(_track(context, 0)));

  /// 卡标题：横滑卡 15/20、网格副卡 13/18，字重都压到 Medium —— 封面是主角。
  TextStyle _cardTitleStyle(
    BuildContext context,
    bool dark, {
    bool small = false,
  }) =>
      (small
              ? MeiloType.footnote(_track(context, -0.08))
              : MeiloType.subheadline(_track(context, 0.15)))
          .copyWith(fontWeight: FontWeight.w500, color: MeiloSkin.text(dark));

  /// 卡副标。
  TextStyle _cardSubStyle(BuildContext context, bool dark) =>
      MeiloType.footnote(_track(context, -0.08))
          .copyWith(color: MeiloSkin.sub(dark));

  Widget _sectionTitle(
    BuildContext context,
    bool dark,
    String title,
    VoidCallback? onMore,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: MeiloSkin.pagePad,
        vertical: _kSectionPadV,
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeiloType.title3(_track(context, 0.15))
                  .copyWith(color: MeiloSkin.text(dark)),
            ),
          ),
          if (onMore != null)
            Pressable(
              onTap: onMore,
              builder: (BuildContext context, bool pressed) => Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Opacity(
                  opacity: pressed ? 0.55 : 1.0,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        '查看全部',
                        style: MeiloType.footnote(_track(context, -0.08))
                            .copyWith(
                              color: MeiloSkin.musicBrandAccent(
                                context,
                                override: SkinScope.maybeOf(context)?.accent,
                              ),
                            ),
                      ),
                      Icon(
                        AppIcons.chevronRight,
                        size: 16,
                        color: MeiloSkin.musicBrandAccent(
                          context,
                          override: SkinScope.maybeOf(context)?.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 封面：等比裁切 + 0.5dp 描边。
  ///
  /// 不用 common.dart 的 [CoverArt]：它按取色板画渐变占位，而 MeiloX 版式要的
  /// 是纯图 + 极细描边，占位也要安静（不闪白、不放转圈）。
  /// 圆角只取 [IosKit.cardRadius] 一档：整页卡片（主推、网格、横滑）同弧度。
  Widget _cover(
    BuildContext context,
    String? url, {
    double radius = IosKit.cardRadius,
    /// 实际显示宽度；给了就按 (width * dpr) 解码，别把 120dp 小卡按半屏解码。
    double? width,
    int? cacheWidth,
  }) {
    final BorderRadius corners = BorderRadius.circular(radius);
    // 没给实际宽度时才退回半屏估算：每个调用点应传自己的可见宽度，
    // 让 120~152dp 的横滑卡不再按 screenWidth*0.5*dpr 全尺寸解码。
    final int px =
        cacheWidth ??
        ((width ?? MediaQuery.sizeOf(context).width * 0.5) *
                MediaQuery.devicePixelRatioOf(context))
            .round();
    // 封面升 https + 按显示尺寸向图床要合适大小（coverRequestUrl 内部已含
    // secureImageUrl）。
    final String src = url == null ? '' : coverRequestUrl(url, px: px);
    return ClipRRect(
      borderRadius: corners,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (src.isEmpty)
            const _CoverPlaceholder()
          else
            CachedNetworkImage(
              imageUrl: src,
              fit: BoxFit.cover,
              memCacheWidth: px,
              fadeInDuration: const Duration(milliseconds: 180),
              placeholder: (BuildContext context, String _) =>
                  const _CoverPlaceholder(),
              // 网易云图床认 UA 不认 Referer，不带头直接 403（见 core/net_image.dart）。
              httpHeaders: imageHeadersFor(src),
              errorWidget: (BuildContext context, String url, Object error) =>
                  const _CoverPlaceholder(),
            ),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: corners,
                // #8E8E93 × α0.35（HomeScreen.kt:210）：深浅两套都成立的中性灰，
                // 没有它浅色封面会溶进白底。
                border: Border.all(color: const Color(0x598E8E93), width: 0.5),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _skeleton(BuildContext context, bool dark) {
    final Color block = MeiloSkin.hairline(dark);
    final double width = MediaQuery.sizeOf(context).width;
    final double cellW =
        (width - MeiloSkin.pagePad * 2 - _kGridSpacing) / _kGridColumns;
    Widget bar(double w, double h, {double radius = 6}) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: block,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(
        top: _topInset(context),
        left: MeiloSkin.pagePad,
        right: MeiloSkin.pagePad,
        bottom:
            calculateBottomInset(
              context,
              hasActiveTrack: widget.state.hasActiveTrack,
              measured: widget.state.bottomClusterHeight,
            ) +
            24,
      ),
      children: <Widget>[
        // 骨架态也先立标题：三态切换时标题不会跳出来又缩回去。
        Text('发现', style: _largeTitleStyle(context, dark)),
        const SizedBox(height: _kTitleToContent),
        // 题材胶囊行（对齐真实首段 _chipRow）
        SizedBox(
          height: _kChipHeight,
          child: Row(
            children: <Widget>[
              bar(56, _kChipHeight, radius: MeiloSkin.radiusPill),
              const SizedBox(width: _kChipGap),
              bar(64, _kChipHeight, radius: MeiloSkin.radiusPill),
              const SizedBox(width: _kChipGap),
              bar(52, _kChipHeight, radius: MeiloSkin.radiusPill),
            ],
          ),
        ),
        const SizedBox(height: _kBlockSpacing),
        // 满宽主推卡（对齐真实第二段 _hero）
        AspectRatio(
          aspectRatio: _kHeroAspect,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: block,
              borderRadius: BorderRadius.circular(_kHeroCoverRadius),
            ),
          ),
        ),
        const SizedBox(height: _kBlockSpacing),
        // 热播榜 2 列网格占位（对齐真实第三段 _rankedGrid）
        bar(72, 18),
        const SizedBox(height: _kSectionPadV),
        Row(
          children: <Widget>[
            for (int c = 0; c < _kGridColumns; c++) ...<Widget>[
              if (c > 0) const SizedBox(width: _kGridSpacing),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: cellW,
                    height: cellW,
                    decoration: BoxDecoration(
                      color: block,
                      borderRadius: BorderRadius.circular(_kGridCoverRadius),
                    ),
                  ),
                  const SizedBox(height: 8),
                  bar(cellW * 0.72, 13),
                  const SizedBox(height: 6),
                  bar(cellW * 0.45, 11),
                ],
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _failedState(BuildContext context, bool dark) => _statePage(
    context,
    dark,
    _stateCard(
      context,
      dark,
      title: '未能加载今日书目',
      body: '网络暂时不可用，请轻点重试。',
      action: '重试',
      onTap: _retry,
    ),
  );

  Widget _emptyState(BuildContext context, bool dark) => _statePage(
    context,
    dark,
    _stateCard(
      context,
      dark,
      title: '今日书目暂为空',
      body: '请稍后再来，或先前往书库收听已收藏内容。',
      action: '去书库',
      onTap: widget.onOpenLibrary,
    ),
  );

  /// 失败/空态共用的页面骨架：大标题照常立在原位，只把内容区换成一张卡片，
  /// 这样从骨架切到失败态时标题不会瞬移。
  Widget _statePage(BuildContext context, bool dark, Widget card) {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.only(
        top: _topInset(context),
        bottom:
            calculateBottomInset(
              context,
              hasActiveTrack: widget.state.hasActiveTrack,
              measured: widget.state.bottomClusterHeight,
            ) +
            24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _largeTitle(context, dark),
          const SizedBox(height: _kTitleToContent),
          card,
        ],
      ),
    );
  }

  /// 失败/空态卡：观感交给 IosEmpty + IosGroupedCard（图标、标题、说明、动作
  /// 四段与设置页同一套），行为仍是原来的 onTap，调用点不用改。
  Widget _stateCard(
    BuildContext context,
    bool dark, {
    required String title,
    required String body,
    required String action,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
      child: IosGroupedCard(
        dark: dark,
        children: <Widget>[
          IosEmpty(
            icon: AppIcons.cloudOff,
            title: title,
            message: body,
            action: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Container(
                height: MeiloSkin.controlHeight,
                padding: const EdgeInsets.symmetric(horizontal: 22),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  // 反色实心按钮：深浅两套都不需要额外强调色令牌。
                  color: MeiloSkin.text(dark),
                  borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
                ),
                child: Text(
                  action,
                  style: MeiloType.subheadline(_track(context, -0.24)).copyWith(
                    fontWeight: FontWeight.w600,
                    color: dark ? Colors.black : Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Map<String, List<BookMeta>> _genres(HomeFeed feed) {
    final Map<String, List<BookMeta>> out = <String, List<BookMeta>>{};
    // 先按源站栏目顺序定序，再把 categories 里多出来的键补到后面：
    // 板块次序不随接口返回顺序抖动。
    for (final String name in EchoCategories.topNames) {
      final List<BookMeta>? list = feed.categories[name];
      if (list != null && list.isNotEmpty) out[name] = list;
    }
    feed.categories.forEach((String k, List<BookMeta> v) {
      if (out.containsKey(k) || v.isEmpty) return;
      out[k] = v;
    });
    return out;
  }

  /// 字距：用户的字距开关是绝对值，必须和版式档位叠加，不能直接覆盖。
  double _track(BuildContext context, double table) {
    final double user =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    return user - MeiloType.defaultTracking + table;
  }

  // ── 音乐模式 ────────────────────────────────────────────────────────────────

  Widget _musicPage(BuildContext context, bool dark) {
    if (_musics.isEmpty) {
      // 骨架/错误态没有滚动视图挂着 _musicScroll：先复位，避免顶栏卡在折叠态。
      _resetCollapse(true);
      return _musicFailed
          ? _musicError(context, dark)
          : _musicSkeleton(context, dark);
    }
    return _musicScrollable(context, dark);
  }

  Widget _musicError(BuildContext context, bool dark) => _statePage(
    context,
    dark,
    _stateCard(
      context,
      dark,
      title: '没能取到今日推荐',
      body: '网络或源站在打盹，点一下重试。',
      action: '重试',
      onTap: _retryMusic,
    ),
  );

  Widget _musicScrollable(BuildContext context, bool dark) {
    final double width = MediaQuery.sizeOf(context).width;
    return RepaintBoundary(
      child: CustomScrollView(
      key: const PageStorageKey<String>('view-discover-music'),
      controller: _scroll,
      scrollCacheExtent: const ScrollCacheExtent.pixels(640),
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: <Widget>[
        SliverPadding(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
          sliver: CupertinoSliverRefreshControl(onRefresh: _refreshMusic),
        ),
        SliverPadding(
          padding: const EdgeInsets.only(top: _kTitleInset),
          sliver: SliverList(
            // 与听书分支同一条纪律：每个板块独立成 SliverList 的 child，
            // 视口外按需回收（竖向虚拟化），不再整页塞进一个 Column。
            delegate: SliverChildListDelegate(<Widget>[
              _largeTitle(context, dark),
              const SizedBox(height: _kTitleToContent),
              ..._musicSections(context, dark, width),
            ]),
          ),
        ),
        // 「浏览曲风」：Apple Music Browse 式两列渐变磁贴，12 个曲风一眼看全。
        // 曲风词直接当分类筛选（命中 _kMusicCats）或交给外部入口打开。
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              MeiloSkin.pagePad,
              _kBlockSpacing + _kSectionPadV,
              MeiloSkin.pagePad,
              _kSectionPadV,
            ),
            child: Text(
              '浏览曲风',
              key: const ValueKey<String>('discover-browse-genres-title'),
              style: MeiloType.title3(_track(context, 0.15))
                  .copyWith(color: MeiloSkin.text(dark)),
            ),
          ),
        ),
        SliverCategoryGrid(
          key: const ValueKey<String>('discover-genre-grid'),
          padding: EdgeInsets.fromLTRB(
            MeiloSkin.pagePad,
            0,
            MeiloSkin.pagePad,
            calculateBottomInset(
                  context,
                  hasActiveTrack: widget.state.hasActiveTrack,
                  measured: widget.state.bottomClusterHeight,
                ) +
                24,
          ),
          labels: kMusicGenreTiles.keys.toList(growable: false),
          onTap: (String genre) {
            if (_kMusicCats.contains(genre)) {
              _pickMusicCat(genre);
              _scroll.animateTo(
                0,
                duration: Motion.of(context, const Duration(milliseconds: 280)),
                curve: Curves.easeOutCubic,
              );
            } else {
              widget.onOpenCategory?.call(genre);
            }
          },
        ),
      ],
      ),
    );
  }

  Future<void> _openSourceSheet() async {
    await showMusicSourceSheet(
      context,
      sources: _sources,
      onChanged: (MusicSources next) {
        // 落盘到 state；本页的 _syncSourcesFromState 监听会跟着重排 + 补拉。
        widget.state.setHomeRecSources(
          enabledIds: next.enabledIds,
          orderIds: next.orderIds,
        );
      },
    );
  }

  /// 分类胶囊（整页一个，三家共用）→ 编辑精选横滑 → 每个来源一块。
  ///
  /// 板块顺序 = 用户排的来源顺序（与首页同一套「推荐来源」偏好）。只有一家时
  /// 标题不带平台名；多家都带，否则两段「热门歌单」摞在一起分不清是哪个源的。
  /// 多家时顶部多一条 Apple Music Browse 式编辑精选横滑，各平台主打歌单并排。
  List<Widget> _musicSections(BuildContext context, bool dark, double width) {
    final List<Widget> out = <Widget>[];
    void add(Widget section) {
      if (out.isNotEmpty) out.add(const SizedBox(height: _kBlockSpacing));
      out.add(section);
    }

    final List<MusicPlatform> platforms = <MusicPlatform>[
      for (final MusicPlatform p in _sources.enabled)
        if (_musics[p] != null) p,
    ];
    // 多平台判定锁定用户开启的来源数（而非已返回的平台数）：避免第一家先到时
    // 先画 1.12 满宽主推卡、200ms 后第二家返回又突然跳变成 1.45 横滑轮播。
    // 调试/测试注入单家 debugMusicFeeds 时以注入份数为准，保持单源测试契约。
    final bool multi =
        (widget.debugMusicFeeds != null
            ? platforms.length
            : _sources.enabled.length) >
        1;

    // 分类胶囊是整页的筛选器，摆在所有来源段之上（三家都吃这个分类，见
    // _pickMusicCat）。用 _sources.enabled 而非 platforms 判空：切分类清空
    // _musics 重取的这一小段里，胶囊不能跟着消失。
    if (_sources.enabled.isNotEmpty) {
      add(_filterChipRow(context, dark, _musicTag));
    }

    // 换分类时整段内容做一次淡入淡出；key 随分类变化，让 AnimatedSwitcher
    // 认得出「这是新的一屏」。胶囊本身留在 switcher 外面，点完立刻变选中态。
    final Widget content = AnimatedSwitcher(
      duration: Motion.of(context, const Duration(milliseconds: 200)),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: KeyedSubtree(
        key: ValueKey<String>('discover-cat-content-$_musicTag'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _musicContentSections(context, dark, width, platforms, multi),
        ),
      ),
    );
    add(content);

    return out;
  }

  /// 分类下的实际内容：编辑精选横滑 + 各平台歌单 / 榜单段。
  List<Widget> _musicContentSections(
    BuildContext context,
    bool dark,
    double width,
    List<MusicPlatform> platforms,
    bool multi,
  ) {
    final List<Widget> out = <Widget>[];
    void add(Widget section) {
      if (out.isNotEmpty) out.add(const SizedBox(height: _kBlockSpacing));
      out.add(section);
    }

    // 编辑精选：每家取第一条歌单，并排放进杂志比例的横滑 banner。
    // 多平台下只要有至少 1 家返回就稳定使用编辑精选横滑（避免加载中途版式跳变）；
    // 只有单平台时走满宽主推卡，不再叠一条 carousel。
    final List<(MusicPlatform, MusicPlaylist)> featuredEntries =
        <(MusicPlatform, MusicPlaylist)>[
      for (final MusicPlatform p in platforms)
        if (_musics[p]!.playlists.isNotEmpty)
          (p, _musics[p]!.playlists.first),
    ];
    if (multi && featuredEntries.isNotEmpty) {
      final double cardW =
          (width - MeiloSkin.pagePad * 2 - 20).clamp(240.0, 360.0);
      add(
        SnapRow(
          key: const ValueKey<String>('discover-featured-carousel'),
          height: cardW / 1.45,
          step: cardW + 12,
          padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
          spacing: 12,
          itemCount: featuredEntries.length,
          itemBuilder: (BuildContext context, int i) =>
              _featuredEditorialCard(
            context,
            dark,
            featuredEntries[i].$1,
            featuredEntries[i].$2,
            cardW,
            playKey: i == 0
                ? const ValueKey<String>('discover-featured-play')
                : null,
          ),
        ),
      );
    } else if (featuredEntries.isNotEmpty) {
      // 单平台：保留原来的满宽主推卡，没有「热门歌单」标题、没有平台后缀。
      add(
        _featuredPlaylist(
          context,
          dark,
          featuredEntries.first.$1,
          featuredEntries.first.$2,
        ),
      );
    }

    for (final MusicPlatform platform in platforms) {
      final MusicFeed feed = _musics[platform]!;
      // 主推卡（满宽或横滑）已经把各家第一条展示过了，歌单横滑排只铺剩下的。
      // 单条 fixture：skip(1) 会把唯一一张吃掉，所以只有 >1 条才跳第一条。
      final List<MusicPlaylist> all = feed.playlists
          .take(_kPlaylistRowLimit)
          .toList(growable: false);
      final List<MusicPlaylist> rowItems =
          (featuredEntries.isNotEmpty && all.length > 1 ? all.skip(1) : all)
              .toList(growable: false);
      final List<MusicPlaylist> toplists = feed.toplists
          .take(_kToplistLimit)
          .toList(growable: false);
      final String name = platform.label;

      if (rowItems.isNotEmpty) {
        add(
          _musicPlaylistRow(
            context,
            dark,
            multi ? '热门歌单 · $name' : null,
            rowItems,
            width,
          ),
        );
      }
      if (toplists.isNotEmpty) {
        add(_playlistRow(context, dark, multi ? '榜单 · $name' : '榜单', toplists));
      }
    }

    if (_musicLoading) {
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
              color: MeiloSkin.sub(dark),
            ),
          ),
        ),
      );
    }
    return out;
  }

  /// 编辑精选横滑卡：1.45 宽高比的杂志比例，平台小标 + 两行标题 + 播放量 +
  /// 右下播放锚点。支持点击与长按（与满宽主推卡同一套 context menu）。
  Widget _featuredEditorialCard(
    BuildContext context,
    bool dark,
    MusicPlatform platform,
    MusicPlaylist playlist,
    double width, {
    ValueKey<String>? playKey,
  }) {
    final Color weak = Colors.white.withValues(alpha: 0.82);
    final String? count = _countLabel(playlist);
    return Semantics(
      button: true,
      label: '${platform.label} ${playlist.name}',
      child: AppleCardPressable(
        borderRadius: _kFeatureRadius,
        onTap: () => _openPlaylist(playlist),
        onLongPress: () {
          HapticFeedback.selectionClick();
          _longPressPlaylist(context, dark, playlist);
        },
        child: SizedBox(
          width: width,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_kFeatureRadius),
            child: AspectRatio(
              aspectRatio: 1.45,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  _cover(
                    context,
                    playlist.cover,
                    radius: _kFeatureRadius,
                    width: width,
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[
                          const Color(0x00000000),
                          Color.fromRGBO(0, 0, 0, _kHeroScrimAlpha),
                        ],
                        stops: const <double>[0.40, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    top: 14,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x66000000),
                        borderRadius:
                            BorderRadius.circular(MeiloSkin.radiusPill),
                      ),
                      child: Text(
                        _editorialBadge(platform, playlist, multi: true),
                        style: MeiloType.caption1(_track(context, 0))
                            .copyWith(color: weak),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 14,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                playlist.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: MeiloType.title2(_track(context, -0.26))
                                    .copyWith(color: Colors.white),
                              ),
                              if (count != null) ...<Widget>[
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(AppIcons.play, size: 14, color: weak),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        count,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MeiloType.footnote(
                                          _track(context, 0),
                                        ).copyWith(color: weak),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        _PlayDot(key: playKey, size: 38),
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

  // ---- 音乐模式的分类胶囊（筛选器） --------------------------------------

  /// MeiloX 发现页的分类清单（FindMusicVIewModel.kt:21，首项「全部」默认选中）。
  ///
  /// 上游有 70 多个，这里取「全部」+ 16 个常用项：再多也只是横滑长度，而每切
  /// 一次三家各现取一次。顺序照抄上游，别自己按热度重排。
  /// 「榜单」不作为分类：它不是真题材，跨平台含义对不上（网易云按自有榜单分类、
  /// QQ/酷狗映射不到），榜单本来就有各家的独立横滑排，去掉这颗免得点了像没反应。
  static const List<String> _kMusicCats = <String>[
    '全部',
    '华语',
    '欧美',
    '日语',
    '韩语',
    '粤语',
    '流行',
    '摇滚',
    '民谣',
    '电子',
    '说唱',
    '轻音乐',
    '爵士',
    '古典',
    '古风',
    '影视原声',
    'ACG',
  ];

  Widget _filterChipRow(BuildContext context, bool dark, String selected) {
    const List<String> names = _kMusicCats;
    // 选中态用音乐强调色（绯红 / 用户自定义色）：深色模式下默认强调色是纯白，
    // 若再走 MeiloSkin.accent 会得到白底白字。musicAccent 永远是有彩度的品牌色。
    final Color on = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    return SizedBox(
      height: _kChipHeight,
      child: ListView.separated(
        controller: _chipScroll,
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
        itemCount: names.length,
        separatorBuilder: (BuildContext context, int i) =>
            const SizedBox(width: _kChipGap),
        itemBuilder: (BuildContext context, int i) {
          final String name = names[i];
          final bool isOn = name == selected;
          return Container(
            key: _chipKeys[i],
            child: _chip(
              context,
              dark,
              name,
              selected: isOn,
              selectedFill: on,
              onPick: isOn ? null : () => _pickMusicCat(name),
            ),
          );
        },
      ),
    );
  }

  // ---- 满宽主推卡（FeaturedPlaylistCard） --------------------------------

  /// 编辑精选 / 满宽主推卡的左上眉标文案。
  ///
  /// 多平台时优先报平台名（选了具体分类时附带分类名），避免 QQ 把播放量文案
  /// 塞进 `tag` 字段导致角标错印成「12.3 万播放」且丢失平台归属；单平台时若
  /// 有编辑推荐语（如网易云 copywriter）则展示它，否则显示当前分类或「编辑精选」。
  String _editorialBadge(
    MusicPlatform platform,
    MusicPlaylist playlist, {
    required bool multi,
  }) {
    if (multi) {
      return _musicTag != '全部'
          ? '${platform.label} · $_musicTag'
          : platform.label;
    }
    final String tag = playlist.tag.trim();
    final bool isEditorialCopy =
        tag.isNotEmpty &&
        !tag.endsWith('播放') &&
        tag != 'QQ歌单' &&
        tag != '酷狗歌单';
    if (isEditorialCopy) return tag;
    return _musicTag != '全部' ? _musicTag : '编辑精选';
  }

  /// 圆角 18、比例 1.12、左右各 16；压暗从 45% 起，右下角 40dp 播放锚点
  /// 与主推卡同款，左下 Title2 22/28 两行 + 播放量。
  Widget _featuredPlaylist(
    BuildContext context,
    bool dark,
    MusicPlatform platform,
    MusicPlaylist playlist,
  ) {
    final Color weak = Colors.white.withValues(alpha: 0.82);
    return Semantics(
      button: true,
      label: playlist.name,
      child: AppleCardPressable(
        borderRadius: _kFeatureRadius,
        onTap: () => _openPlaylist(playlist),
        onLongPress: () {
          HapticFeedback.selectionClick();
          _longPressPlaylist(context, dark, playlist);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_kFeatureRadius),
            child: AspectRatio(
              aspectRatio: _kHeroAspect,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  _cover(
                    context,
                    playlist.cover,
                    radius: _kFeatureRadius,
                    width:
                        MediaQuery.sizeOf(context).width -
                        MeiloSkin.pagePad * 2,
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[
                          const Color(0x00000000),
                          Color.fromRGBO(0, 0, 0, _kHeroScrimAlpha),
                        ],
                        stops: const <double>[0.45, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 18,
                    right: 18,
                    bottom: 18,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                _editorialBadge(
                                  platform,
                                  playlist,
                                  multi: false,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeiloType.caption1(_track(context, 0))
                                    .copyWith(color: weak),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                playlist.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: MeiloType.title2(_track(context, -0.26))
                                    .copyWith(color: Colors.white),
                              ),
                              if (_countLabel(playlist) != null) ...<Widget>[
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(AppIcons.play, size: 15, color: weak),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        _countLabel(playlist)!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MeiloType.subheadline(
                                          _track(context, -0.23),
                                        ).copyWith(color: weak),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        const _PlayDot(
                          key: ValueKey<String>('discover-featured-play'),
                          size: 40,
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

  /// 歌单横滑卡宽：略大于榜单卡，在 iOS 26 Apple Music 浏览流里建立
  /// 「编辑精选大卡 > 热门歌单中卡 > 榜单小卡」的视觉层级。
  double _playlistCardWidth(double viewportWidth) =>
      (viewportWidth * 0.42).clamp(142.0, 168.0).toDouble();

  /// 横滑榜单卡宽沿用听书那排：0.38×viewport，夹在 120–152。
  double _musicCardWidth(BuildContext context) =>
      (MediaQuery.sizeOf(context).width * 0.38).clamp(120.0, 152.0).toDouble();

  /// iOS 26 Apple Music 风格热门歌单横滑排：干净 1:1 圆角封面（不压黑底播放量
  /// 胶囊）+ 2 行标题 + 1 行克制副标（优先播放量、退回曲目数），整卡吸附滚动。
  Widget _musicPlaylistRow(
    BuildContext context,
    bool dark,
    String? title,
    List<MusicPlaylist> items,
    double viewportWidth,
  ) {
    final double w = _playlistCardWidth(viewportWidth);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (title != null) _sectionTitle(context, dark, title, null),
        SnapRow(
          height: w + 8 + _titleReserve(context) + 2 + _subLineHeight(context),
          step: w + _kRowGap,
          padding: const EdgeInsets.symmetric(horizontal: _kRowPadH),
          spacing: _kRowGap,
          itemCount: items.length,
          itemBuilder: (BuildContext context, int i) =>
              _musicPlaylistCard(context, dark, items[i], w),
        ),
      ],
    );
  }

  /// 干净歌单卡：1:1 圆角 12 封面 + 下方 2 行标题 + 1 行播放量/曲目数副标。
  Widget _musicPlaylistCard(
    BuildContext context,
    bool dark,
    MusicPlaylist playlist,
    double w,
  ) {
    final String sub = _countLabel(playlist) ?? '';
    return Semantics(
      button: true,
      label: sub.isEmpty ? playlist.name : '${playlist.name}，$sub',
      child: AppleCardPressable(
        borderRadius: _kGridCoverRadius,
        onTap: () => _openPlaylist(playlist),
        onLongPress: () {
          HapticFeedback.selectionClick();
          _longPressPlaylist(context, dark, playlist);
        },
        child: SizedBox(
          width: w,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AspectRatio(
                aspectRatio: 1,
                child: _cover(
                  context,
                  playlist.cover,
                  radius: _kGridCoverRadius,
                  width: w,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: _titleReserve(context),
                child: Text(
                  playlist.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _cardTitleStyle(context, dark, small: false),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _cardSubStyle(context, dark),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 歌单/主推卡统一口径：优先展示播放量（如「12.3万 播放」），拿不到播放量时
  /// 退回曲目数（「42 首」）；两者都没有返回 null。
  String? _countLabel(MusicPlaylist playlist) {
    if (playlist.playCount > 0) {
      return '${formatPlayCount(playlist.playCount)} 播放';
    }
    if (playlist.trackCount > 0) return '${playlist.trackCount} 首';
    return null;
  }

  /// 榜单横滑一排：与歌单同一张卡，只把封面圆角放大到 16、标题放大到 15/20。
  Widget _playlistRow(
    BuildContext context,
    bool dark,
    String title,
    List<MusicPlaylist> items,
  ) {
    final double w = _musicCardWidth(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _sectionTitle(context, dark, title, null),
        // 吸附到整卡位，避免松手后封面停在半张（与首页/歌手页同一套）。
        SnapRow(
          height: w + 8 + _titleReserve(context) + 2 + _subLineHeight(context),
          step: w + _kRowGap,
          padding: const EdgeInsets.symmetric(horizontal: _kRowPadH),
          spacing: _kRowGap,
          itemCount: items.length,
          itemBuilder: (BuildContext context, int i) =>
              _playlistTile(context, dark, items[i], w, small: false),
        ),
      ],
    );
  }

  Widget _playlistTile(
    BuildContext context,
    bool dark,
    MusicPlaylist playlist,
    double w, {
    required bool small,
  }) {
    final double subHeight = _subLineHeight(context);
    return Semantics(
      button: true,
      label: '${playlist.name}，${playlist.subtitle}',
      child: AppleCardPressable(
        borderRadius: _kRowCoverRadius,
        onTap: () => _openPlaylist(playlist),
        onLongPress: () {
          HapticFeedback.selectionClick();
          _longPressPlaylist(context, dark, playlist);
        },
        child: SizedBox(
          width: w,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AspectRatio(
                aspectRatio: 1,
                child: _cover(
                  context,
                  playlist.cover,
                  radius: _kRowCoverRadius,
                  width: w,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: small ? subHeight * 2 : _titleReserve(context),
                child: Text(
                  playlist.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _cardTitleStyle(context, dark, small: small),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                playlist.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _cardSubStyle(context, dark),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 音乐模式骨架：对齐真实 iOS 26 布局 —— 大标题（含来源药丸）+ 分类胶囊 +
  /// 编辑精选大卡 + 热门歌单横滑排 + 榜单横滑排，并留出底栏与 MiniPlayer 避让。
  Widget _musicSkeleton(BuildContext context, bool dark) {
    final Color block = MeiloSkin.hairline(dark);
    final double width = MediaQuery.sizeOf(context).width;
    final bool multi = _sources.enabled.length > 1;
    final double featuredW =
        (width - MeiloSkin.pagePad * 2 - 20).clamp(240.0, 360.0);
    final double playlistW = _playlistCardWidth(width);
    final double toplistW = _musicCardWidth(context);
    Widget bar(double w, double h, {double radius = 6}) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: block,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
    Widget padded(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
      child: child,
    );
    Widget cardRow(double cardW, double radius) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
      child: Row(
        children: <Widget>[
          for (int i = 0; i < 3; i++)
            Padding(
              padding: EdgeInsets.only(left: i == 0 ? 0 : _kRowGap),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: cardW,
                    height: cardW,
                    decoration: BoxDecoration(
                      color: block,
                      borderRadius: BorderRadius.circular(radius),
                    ),
                  ),
                  const SizedBox(height: 8),
                  bar(cardW * 0.82, 13),
                  const SizedBox(height: 6),
                  bar(cardW * 0.48, 11),
                ],
              ),
            ),
        ],
      ),
    );

    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(
        top: _topInset(context),
        bottom:
            calculateBottomInset(
              context,
              hasActiveTrack: widget.state.hasActiveTrack,
              measured: widget.state.bottomClusterHeight,
            ) +
            24,
      ),
      children: <Widget>[
        _largeTitle(context, dark),
        const SizedBox(height: _kTitleToContent),
        // 分类胶囊行
        padded(
          SizedBox(
            height: _kChipHeight,
            child: Row(
              children: <Widget>[
                bar(56, _kChipHeight, radius: MeiloSkin.radiusPill),
                const SizedBox(width: _kChipGap),
                bar(48, _kChipHeight, radius: MeiloSkin.radiusPill),
                const SizedBox(width: _kChipGap),
                bar(56, _kChipHeight, radius: MeiloSkin.radiusPill),
                const SizedBox(width: _kChipGap),
                bar(48, _kChipHeight, radius: MeiloSkin.radiusPill),
              ],
            ),
          ),
        ),
        const SizedBox(height: _kBlockSpacing),
        // 编辑精选（多源 1.45 横滑 / 单源 1.12 满宽）
        if (multi)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
            child: Row(
              children: <Widget>[
                Container(
                  width: featuredW,
                  height: featuredW / 1.45,
                  decoration: BoxDecoration(
                    color: block,
                    borderRadius: BorderRadius.circular(_kFeatureRadius),
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  width: featuredW,
                  height: featuredW / 1.45,
                  decoration: BoxDecoration(
                    color: block,
                    borderRadius: BorderRadius.circular(_kFeatureRadius),
                  ),
                ),
              ],
            ),
          )
        else
          padded(
            AspectRatio(
              aspectRatio: _kHeroAspect,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: block,
                  borderRadius: BorderRadius.circular(_kFeatureRadius),
                ),
              ),
            ),
          ),
        const SizedBox(height: _kBlockSpacing),
        // 热门歌单横滑排
        if (multi) ...<Widget>[
          padded(bar(112, 18)),
          const SizedBox(height: _kSectionPadV),
        ],
        cardRow(playlistW, _kGridCoverRadius),
        const SizedBox(height: _kBlockSpacing),
        // 榜单横滑排
        padded(bar(84, 18)),
        const SizedBox(height: _kSectionPadV),
        cardRow(toplistW, _kRowCoverRadius),
      ],
    );
  }
}

/// 主推卡右下角的实白圆形播放锚点。
class _PlayDot extends StatelessWidget {
  final double size;

  const _PlayDot({super.key, required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0xF2FFFFFF),
      ),
      alignment: Alignment.center,
      child: Icon(
        AppIcons.play,
        size: size * 0.55,
        // 白底盘上的墨色：走皮肤「深色页面」那一档，不再钉死 #101014
        // （换皮肤后这块会与页底同一套炭色，而不是永远一个偏蓝的黑）。
        color: MeiloSkin.page(true),
      ),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder();

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: MeiloSkin.card(dark),
      child: Center(
        child: Icon(AppIcons.musicNote, size: 28, color: MeiloSkin.sub(dark)),
      ),
    );
  }
}
