import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'ios/app_icons.dart';
import 'ios/kit.dart';

import 'package:flutter/cupertino.dart' show CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../account/account_platform.dart';
import '../account/account_store.dart';
import '../account/my_music.dart';
import '../app_mode.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_accent.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../core/skin_controller.dart';
import '../library_layout_store.dart';
import '../library_store.dart';
import '../models.dart';
import '../music_feed.dart';
import '../music_platform.dart';
import '../music_search_rows.dart';
import '../remote_catalog.dart';
import '../state.dart';
import 'common.dart';
import 'music_library_page.dart';
import 'surface.dart';
import 'toast.dart';

// ── 数值，全部照抄 MeiloX 源码 ────────────────────────────────────────────────
/// 顶栏内容高：`IosPinnedListPage.kt:212-256` 是 `statusBar + 62`。
/// 状态栏那一截已由 SafeArea 让开，这里只留 62。
const double _kTopBarHeight = 62;

/// 折叠距离 56dp（同上文件的 collapseThreshold）：滚过这 56dp，
/// 大标题就该被顶栏的中心标题完全接管。
const double _kCollapseDistance = 56;

/// 顶栏渐进模糊：10dp 高斯 + tintIntensity 0.78（同 `IosPinnedListPage`）。
/// 只糊这一条 62dp 的带子：大面积内容区放 blur 会把正文对比度交给「滚到哪一行」，
/// docs/ui-design.md 第 13 行那条铁律说的就是这件事。
const double _kTopTint = 0.82;

/// 列表行：`LibraryMobileLayout.kt:696-737` 封面 54dp、圆角 9dp、与文字间距 12dp。
const double _kRowCover = 54;
const double _kRowGap = 12;

/// 行上下各 6dp，整行落在 66dp（GlasmioListRow 的无副标 52 / 有副标 68 之间）。
const double _kRowPaddingV = 6;

/// 库页入口行：几何照 MeiloX 的 `GlasmioListRow`（gui/IosLists.kt:100-181）
/// —— 行高 52、左右 16、图标 23 且 tint = accent、图标后 12、标题 body 17/22
/// 单行、分隔线画在文字列顶部（左端因此内缩 23+12=35）。
/// 行里只有一行字：说明性文案不写在这里，点不动的时候用 toast 说话。
const double _kEntryRowHeight = 48;
const double _kEntryIcon = 23;
const double _kEntryIconGap = 12;

/// 栅格：`LibraryGridItem` 封面 1:1、圆角 10dp、间距 12dp，参考列宽 180dp。
/// 文字块高度按系统字号现算（见 `_favoriteSlivers` / `_pinSlivers`）。
const double _kGridMinWidth = 180;
const double _kGridGap = 12;

/// 书库栅格封面圆角（PlayingCoverOverlay / AppleCardPressable 共用）。
const double _kCoverRadius = 10;

/// 首页取的「音乐平台」→「可登录账号平台」的换算。
///
/// 两套枚举的 id 故意不同（`wy` vs `netease`，`kg` vs `kugou`）：前者是落盘
/// 的推荐源标识，后者是登录 / cookie 的标识，历史原因不能混。要按首页的
/// 账号顺序排「我的音乐」，就必须有一处显式换算 —— 放在这里，别在 UI 里
/// 靠字符串前缀猜。
AccountPlatform? _accountOf(MusicPlatform platform) => switch (platform) {
  MusicPlatform.netease => AccountPlatform.netease,
  MusicPlatform.qq => AccountPlatform.qq,
  MusicPlatform.kugou => AccountPlatform.kugou,
  MusicPlatform.kuwo || MusicPlatform.migu => null,
};

/// 书库页（两个子档：历史 / 收藏）
///
/// 与播放页共用同一个 AppState：点 ❤️、听过一本，这两档立刻跟着变，
/// 不需要任何手动刷新。
/// - 历史：听过的书（最近在前，同书只留一条，记到具体回次）
/// - 收藏：播放页点过 ❤️ 的书（1:1 栅格，带真实回数角标）
///
/// 音乐模式的四段是平铺的：最近播放、我喜欢、我的歌单（两段来自登录账号）、
/// 我的收藏（App 内 ❤️ 的歌）。账号那两段是网络内容，本页只管取与画，
/// 解析在 `account/my_music.dart`。
///
/// 冷启动后内存库是空的，而收藏里只存了 bookId —— 若直接按库过滤，
/// 会出现「数字有、网格空」。所以 [onEnsureBook] 会把库里缺的收藏书
/// 按源站 id 重新取集表补回来；收藏只在播放页发生，那本书必然已进
/// 历史，取表链路与历史行完全一致。
///
/// 视觉按 MeiloX 的现役结构落地（`LibraryScreen.kt:65`）：自绘平底页面 +
/// 滚动折叠的顶栏 + 不透明的行与栅格。库页在 MeiloX 里是**纯平**的，没有
/// 极光、没有分区卡片，所以这里盖掉主壳的环境光层。
class ShelfView extends StatefulWidget {
  final AppState state;
  final CoverPalette palette;
  final Future<void> Function(String bookId) onOpenBook;
  final VoidCallback? onResumeCurrent;

  /// 打开历史里另一本书的某一回（需要先把远程书收编进库）。
  final Future<void> Function(String bookId, int ep)? onOpenHistory;
  final VoidCallback onOpenDiscover;

  /// 把一本只在收藏里、内存库中还没取回来的书补进库（由 Shell 注入）。
  /// 返回 true 表示已入 [AppState.db]，这时才值得刷新界面。
  final Future<bool> Function(String bookId)? onEnsureBook;

  /// 打开一张歌单（「我的歌单」行、「我喜欢 · 查看全部」）。Shell 侧与发现页
  /// 共用同一个压层入口，播放行为也一致。
  final void Function(MusicPlaylist playlist)? onOpenPlaylist;

  /// 打开艺术家页（「已置顶 / 最近添加」里收藏过的歌手）。
  ///
  /// 可选：单测只 pump 这一页时不必造一个艺术家页，默认 null 时歌手卡点下去
  /// 什么都不发生 —— 旧测试因此一行都不用改。
  final void Function(MusicSearchRow row)? onOpenArtist;

  /// 音乐库里那四个入口（最近播放 / 我喜欢 / 我的歌单 / 我的收藏）。
  ///
  /// 库页只留入口，列表在二级页里看（`ui/music_library_page.dart`）。压层要
  /// 走 Shell 的层栈，否则底栏不会让位，二级页只有半个屏幕的体面。
  final void Function(MusicListRequest request)? onOpenMusicList;

  const ShelfView({
    super.key,
    required this.state,
    required this.palette,
    required this.onOpenBook,
    this.onResumeCurrent,
    this.onOpenHistory,
    this.onEnsureBook,
    this.onOpenPlaylist,
    this.onOpenArtist,
    this.onOpenMusicList,
    required this.onOpenDiscover,
  });

  @override
  State<ShelfView> createState() => _ShelfViewState();
}

class _ShelfViewState extends State<ShelfView>
    with SingleTickerProviderStateMixin {
  /// 换档时内容淡入一次：胶囊滑过去的同时，下面那一片跟着浮上来，
  /// 比「咔嚓换一张表」顺。
  late final AnimationController _fadeCtl;
  late final Animation<double> _fade;

  /// 顶栏折叠进度跟着滚动走，用 [ValueNotifier] 而不是 setState：
  /// 每帧都动的只有那一条 62dp 的带子，不该让整页跟着重建。
  final ValueNotifier<double> _collapse = ValueNotifier<double>(0);
  final ScrollController _scroll = ScrollController();

  int _subTab = 0; // 0: 历史, 1: 收藏

  /// 正在补取的收藏书 id，避免同一本反复发请求。
  final Set<String> _hydrating = {};

  /// 本次会话已经补取失败的收藏书：源站没有这一本时，别让每次 build 都再打
  /// 一次网络（收藏页每帧都会排一次补取）。下拉刷新时清空，给它一次重试机会。
  final Set<String> _hydrateFailed = {};

  /// 账号里的「我喜欢 / 我的歌单」。null = 还没读完登录态。
  MyMusic? _mine;

  /// 音乐库夹子里的收藏（专辑 / 歌手）。只用来决定那两行点下去是进页还是
  /// 弹一句「还没有」。
  List<LibraryEntry> _library = const <LibraryEntry>[];

  /// 首页入口的显隐与顺序（Task 17）。默认是全显示、MusicListKind 原序。
  LibraryEntriesLayout _layout = LibraryEntriesLayout.defaults;

  /// 正在编辑入口布局（显隐 + 拖拽排序）。
  bool _editingEntries = false;

  /// 首页「已置顶」区。空 = 整块不画（不占位）。
  List<LibraryPin> _pins = const <LibraryPin>[];
  bool _loadingMine = false;
  int _mineGen = 0;

  /// 上一次排「我的音乐」用的账号/推荐位顺序。首页顺序在别处改过时用它判断
  /// 需不需要立刻重排「我喜欢 / 我的歌单」。
  String _lastOrderKey = '';

  @override
  void initState() {
    super.initState();
    _loadLibrary();
    // 收藏可能在别处发生（专辑页 / 歌手页 / 音乐库的 ❤️）：订阅版本号，
    // 切回这一页时自动重读，不用杀掉重进。
    LibraryStore.revision.addListener(_onLibraryRevision);
    // 置顶同理：歌手页 / 专辑页 / 二级页置顶后，首页那块「已置顶」必须立刻跟上。
    LibraryPinsStore.revision.addListener(_onPinsRevision);
    widget.state.structuralChanges.addListener(_onStateStructuralChanged);
    _loadLayout();
    _loadPins();
    _fadeCtl = AnimationController(
      vsync: this,
      duration: Motion.base,
      value: 1,
    );
    _fade = CurvedAnimation(parent: _fadeCtl, curve: Curves.easeOut);
    _scroll.addListener(_syncCollapse);
    _lastOrderKey = widget.state.homeRecOrderIds.join(',');
    _loadMine();
  }

  /// 首页账号/推荐位顺序变了：立刻重拉「我的音乐」并重排两段内容。
  void _onStateStructuralChanged() {
    if (!mounted) return;
    final key = widget.state.homeRecOrderIds.join(',');
    if (key == _lastOrderKey) return;
    _lastOrderKey = key;
    unawaited(_loadMine());
  }

  /// 置顶在别处被改过：重读「已置顶」。
  void _onPinsRevision() {
    if (!mounted) return;
    unawaited(_loadPins());
  }

  /// 读首页入口布局；坏数据退回默认（全显示 + 原序）。
  Future<void> _loadLayout() async {
    final layout = await LibraryLayoutStore.load();
    if (!mounted) return;
    setState(() => _layout = layout);
  }

  /// 收藏夹变了（别处收藏 / 取消收藏）就重读一次本地列表。
  void _onLibraryRevision() {
    if (!mounted) return;
    unawaited(_loadLibrary());
  }

  /// 收藏夹里的专辑与歌手（本地 prefs，一条 JSON 一行）。
  Future<void> _loadLibrary() async {
    try {
      final all = await LibraryStore.load();
      if (!mounted) return;
      setState(() => _library = all);
    } catch (_) {
      // 读不出来就当两个夹子都空着。
    }
  }

  /// 下拉刷新：重读本地收藏夹 + 强制重拉账号「我的音乐」。
  ///
  /// 顺手清掉补取失败名单：下拉是用户明确要求「再试一次」，不该被上一次的
  /// 失败挡着。
  Future<void> _refresh() async {
    _hydrateFailed.clear();
    await _loadLibrary();
    await _loadPins();
    await _loadMine(force: true);
    if (mounted) setState(() {});
  }

  /// 读「已置顶」。读不出来就是空着 —— [LibraryPinsStore.load] 本身不抛。
  Future<void> _loadPins() async {
    final pins = await LibraryPinsStore.load();
    if (!mounted) return;
    setState(() => _pins = pins);
  }

  /// 长按卡片：置顶 / 取消置顶。
  ///
  /// 做成一次长按就切换、而不是再弹一张动作表：置顶是**立刻能反悔**的动作
  /// （同一个手势再长按一次就拔掉），为它多一层确认只会让「收进首页」变慢。
  /// 结果写在一句 toast 里，「最多 6 项」时也由它说话。
  Future<void> _togglePin(LibraryPin pin) async {
    final PinToggle result;
    try {
      result = await LibraryPinsStore.toggle(pin);
    } catch (_) {
      // 写盘失败：界面维持原样，只把「没成」说出来，不假装已置顶。
      if (mounted) showToast('置顶没存下来，再试一次');
      return;
    }
    await _loadPins();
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

  /// 「已置顶 / 最近添加」的卡片点下去：按种类进对应的二级页，或起播这首单曲。
  ///
  /// 专辑 / 歌单复用发现页那条 `onOpenPlaylist`（专辑页与歌单页都在 Shell 里），
  /// 歌手走 `onOpenArtist`（与搜索页、收藏歌手同一页），单曲（含有声书）
  /// 一律交给 `onOpenBook` —— 它绑的是 `_openBookFromLibrary`，会回到这本书
  /// 自己的断点（第几回第几秒），并把整本回目铺进待播队列。
  void _openLibraryPin(LibraryPin pin) {
    switch (pin.kind) {
      case LibraryPinKind.album:
      case LibraryPinKind.playlist:
        final open = widget.onOpenPlaylist;
        final entry = pin.toEntry();
        if (open == null || entry == null) return;
        HapticFeedback.selectionClick();
        open(
          _playlistOf(
            entry,
            kind: pin.kind == LibraryPinKind.album ? 'album' : 'playlist',
          ),
        );
      case LibraryPinKind.artist:
        final open = widget.onOpenArtist;
        if (open == null) return;
        final source =
            MusicSearchSource.tryOfId(pin.sourceId) ??
            MusicSearchSource.netease;
        // QQ 歌手只认 singerMid，落盘时 mid 写进了 id；非数字就原样带回。
        final isQqMid =
            source == MusicSearchSource.qq &&
            pin.id.isNotEmpty &&
            int.tryParse(pin.id) == null;
        HapticFeedback.selectionClick();
        open(
          MusicSearchRow(
            kind: MusicSearchKind.artist,
            source: source,
            id: pin.id,
            mid: isQqMid ? pin.id : '',
            title: pin.title,
            subtitle: pin.aliases,
            cover: pin.cover,
          ),
        );
      case LibraryPinKind.song:
        if (pin.bookId.isEmpty) return;
        HapticFeedback.selectionClick();
        // 一律交给 onOpenBook：ShelfView 的它绑的是 Shell 的
        // `_openBookFromLibrary`（resumeSaved: true），内部按
        // pending → resumeOf(ep + 秒) → history(ep) → startEp 精准续播。
        // 早先这里写死 `onOpenHistory(pin.bookId, 1)`：置顶的有声书每次
        // 点开都从第 1 回第 0 秒重来，续播断了。
        widget.onOpenBook(pin.bookId);
    }
  }

  /// 收藏条目 → 能点开的歌单对象（专辑页认 kind 'album'，QQ 专辑还要 mid）。
  MusicPlaylist _playlistOf(LibraryEntry e, {String kind = 'album'}) {
    final platform =
        MusicSearchSource.tryOfId(e.sourceId)?.platform ??
        MusicPlatform.netease;
    final numeric = int.tryParse(e.id);
    return MusicPlaylist(
      id: numeric ?? 0,
      mid: numeric == null ? e.id : '',
      name: e.name,
      cover: e.cover,
      trackCount: e.trackCount,
      source: platform,
      kind: kind,
      quality: e.quality,
    );
  }

  /// 读登录态 → 拉一次「我的音乐」。
  ///
  /// 账号存在本机（[AccountStore]），各页面各自读一次 —— Shell 里没有任何
  /// account 依赖，这条沿用发现页的做法。未登录就停在一个
  /// [MyMusic.loggedOut] 上，界面只多一行灰字提示。
  /// [force] 绕开 [fetchMyMusic] 的 5 分钟缓存 —— 失败重试要真的重打一次。
  Future<void> _loadMine({bool force = false}) async {
    final gen = ++_mineGen;
    _lastOrderKey = widget.state.homeRecOrderIds.join(',');
    AccountBook book = AccountBook.empty;
    try {
      book = await const AccountStore().load();
    } catch (_) {
      // 读盘失败当作未登录：页面照常可用，只是没有账号那两段。
    }
    if (!mounted || gen != _mineGen) return;
    // 支持「我的音乐」的两家：网易云、QQ。谁登录了就拉谁，多个账号就合并 ——
    // 之前写死只读网易云 cookie，只登录 QQ 的用户「我喜欢」永远是空的。
    // 酷狗 / 喜马拉雅的「我的」还没接，不在这里。
    //
    // 合并顺序跟着首页的账号排序走（`MusicSources.resolve` 认不出的 id / 新增
    // 平台都在那一层做容错）：把某家拖到第一位，「我喜欢」与「我的歌单」里
    // 它的内容就排在最前 —— 拖动账号顺序在音乐库里立刻肉眼可见。
    final sources = MusicSources.resolve(
      enabledIds: widget.state.homeRecEnabledIds,
      orderIds: widget.state.homeRecOrderIds,
    );
    final rank = <AccountPlatform, int>{};
    for (final platform in sources.order) {
      final account = _accountOf(platform);
      if (account != null) rank.putIfAbsent(account, () => rank.length);
    }
    const defaults = <AccountPlatform>[
      AccountPlatform.netease,
      AccountPlatform.qq,
      AccountPlatform.kugou,
    ];
    final platforms = List<AccountPlatform>.of(defaults)
      ..sort((a, b) {
        // 排序表里没有的平台排到最后，但彼此保持原来的先后。
        final ra = rank[a] ?? rank.length;
        final rb = rank[b] ?? rank.length;
        if (ra != rb) return ra.compareTo(rb);
        return defaults.indexOf(a).compareTo(defaults.indexOf(b));
      });
    final cookies = <AccountPlatform, String>{};
    for (final p in platforms) {
      final c = book.cookieOf(p);
      if (c != null && c.isNotEmpty) cookies[p] = c;
    }
    if (!mounted || gen != _mineGen) return;
    if (cookies.isEmpty) {
      setState(() {
        _loadingMine = false;
        _mine = const MyMusic.loggedOut(AccountPlatform.netease);
      });
      return;
    }
    setState(() => _loadingMine = true);
    final List<MyMusic> parts;
    try {
      parts = await Future.wait(<Future<MyMusic>>[
        for (final e in cookies.entries)
          fetchMyMusic(platform: e.key, cookie: e.value, force: force),
      ]);
    } catch (_) {
      if (!mounted || gen != _mineGen) return;
      setState(() => _loadingMine = false);
      return;
    }
    if (!mounted || gen != _mineGen) return;
    final liked = <MusicSong>[];
    final likedSeen = <String>{};
    final playlists = <MusicPlaylist>[];
    final subscribed = <MusicPlaylist>[];
    final plSeen = <String>{};
    var uid = '';
    var nickname = '';
    String? err;
    AccountPlatform? shown;
    for (final m in parts) {
      if (m.isLoggedIn) {
        shown ??= m.platform;
        uid = uid.isEmpty ? m.uid : '$uid,${m.uid}';
        if (nickname.isEmpty) nickname = m.nickname;
        for (final s in m.liked) {
          if (likedSeen.add(s.playRid)) liked.add(s);
        }
        for (final pl in m.playlists) {
          if (plSeen.add('${pl.source.id}:${pl.id}')) playlists.add(pl);
        }
        for (final pl in m.subscribed) {
          if (plSeen.add('${pl.source.id}:${pl.id}')) subscribed.add(pl);
        }
      } else if (m.error != null) {
        err ??= m.error;
      }
    }
    setState(() {
      _loadingMine = false;
      _mine = uid.isEmpty
          ? MyMusic(platform: shown ?? AccountPlatform.netease, error: err)
          : MyMusic(
              platform: shown!,
              uid: uid,
              nickname: nickname,
              liked: liked,
              playlists: playlists,
              subscribed: subscribed,
            );
    });
  }

  @override
  void dispose() {
    LibraryStore.revision.removeListener(_onLibraryRevision);
    LibraryPinsStore.revision.removeListener(_onPinsRevision);
    widget.state.structuralChanges.removeListener(_onStateStructuralChanged);
    _scroll
      ..removeListener(_syncCollapse)
      ..dispose();
    _collapse.dispose();
    _fadeCtl.dispose();
    super.dispose();
  }

  void _syncCollapse() {
    if (!_scroll.hasClients) return;
    final p = (_scroll.offset / _kCollapseDistance).clamp(0.0, 1.0);
    if ((_collapse.value - p).abs() > 0.004) _collapse.value = p;
  }

  void _select(int i) {
    if (i == _subTab) return;
    HapticFeedback.selectionClick();
    setState(() => _subTab = i);
    _fadeCtl.forward(from: 0);
  }

  /// 收藏里有、内存库里没有的书，按源站 id 补取回来。
  ///
  /// 走 postFrame：build 期间不能 setState，而补取完成必须刷新界面。
  Future<void> _hydrateFavorites() async {
    if (!mounted) return;
    final ensure = widget.onEnsureBook;
    if (ensure == null) return;
    final missing = _missingFavoriteIds();
    if (missing.isEmpty) return;
    _hydrating.addAll(missing);
    var added = false;
    await Future.wait(
      missing.map((id) async {
        try {
          if (await ensure(id)) {
            added = true;
          } else {
            // 取不回来：这本暂时不可用，本次会话不再重试（下拉可清）。
            _hydrateFailed.add(id);
          }
        } catch (_) {
          _hydrateFailed.add(id);
        } finally {
          _hydrating.remove(id);
        }
      }),
    );
    if (added && mounted) setState(() {});
  }

  /// 还需要补集表的「书」收藏 id。
  ///
  /// 只看书：音乐模式的收藏是歌，补集表链路在音乐库那一侧，书库每帧把它们
  /// 排进补取队列只是白白刷一轮（以前每 200ms 一次空水合）。
  List<String> _missingFavoriteIds() {
    if (widget.onEnsureBook == null) return const <String>[];
    return widget.state.favs
        .where(
          (id) =>
              !_isSong(id) &&
              widget.state.book(id) == null &&
              !_hydrating.contains(id) &&
              !_hydrateFailed.contains(id),
        )
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 皮肤开关在测试里可能不存在（没有 SkinScope），所以走 maybeOf + 默认值。
    final skin = SkinScope.maybeOf(context);
    final tracking = skin?.letterSpacing ?? MeiloType.defaultTracking;
    // 双模式（用户 2026-10-27 的要求：默认听音乐，可切听书）。
    // 树上没有 ModeScope 时按**听书**渲染：那种情况只有「本页被单独 pump」
    // （单测/预览），保持接入双模式之前的两档书库行为，而不是把测试里的书
    // 当成「没听过的歌」。真实 App 里 main.dart:119 把 ModeScope 挂在树顶，
    // 全局默认值仍是 music（app_mode.dart:79）。
    final music = ModeScope.maybeOf(context)?.isMusic ?? false;
    // 音乐库的分类入口 / 编辑按钮是 Apple Music 的品牌位：默认墨色下走
    // 绯红，用户选了彩色强调色则自动跟随。听书侧仍用原来的全局强调色。
    final accent = music
        ? MeiloSkin.musicBrandAccent(
            context,
            override: skin?.accent ?? MeiloAccent.defaultSeed(isDark),
          )
        : skin?.accentFor(isDark) ?? MeiloAccent.defaultSeed(isDark);
    final pageTitle = music ? '音乐库' : '书库';

    return AnimatedContainer(
      // MeiloX 的库页是平底（LibraryScreen.kt:213 浅色直接 0xFFFFFFFF，
      // 深色走 background 纯黑）。纯色走平色、渐变走主题渐变。
      duration: MeiloSkin.accentMorph,
      curve: Curves.easeInOut,
      decoration: const BoxDecoration(color: Colors.transparent),
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          // 只听结构性变更：播放进度每 200ms 的 tick 不该把整页书库重排。
          listenable: widget.state.structuralChanges,
          builder: (context, _) {
            // 书库（听书）的「收藏」只数书：收藏里还混着歌（音乐模式那颗星），
            // 数进来会让「收藏 (N)」和下面网格的卡片数对不上。
            final favCount = widget.state.favs
                .where((id) => !_isSong(id))
                .length;
            // 音乐站（sourceId == kuwo）来的条目不上书架：那些是歌曲/音乐专辑，
            // 不是可续听的书。早期版本会把它们写进历史，这里按来源挡掉。
            final entries = widget.state.history
                .where((h) => h.sourceId != 'kuwo')
                .toList();
            final historyCount = entries.length;
            // 收藏书可能只在收藏里（冷启动后库是空的）：排一次补取。
            // 只有确实存在「未水合的非音乐收藏」时才排 —— 否则 music 模式
            // 每帧都会排一个瞬间返回的空任务。
            if (_missingFavoriteIds().isNotEmpty) {
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => _hydrateFavorites(),
              );
            }

            return LayoutBuilder(
              builder: (context, constraints) {
                // 边距固定 16（LibraryMobileLayout 的横向内距），不按屏宽分档：
                // 书库是「我的东西」列表，宽屏再把行首往里推，同一份内容
                // 在两档里的左右对齐就不一致了。
                const side = MeiloSkin.pagePad;
                final usable = math.max(0.0, constraints.maxWidth - side * 2);
                final columns = math.max(2, usable ~/ _kGridMinWidth);
                final cardWidth =
                    (usable - _kGridGap * (columns - 1)) / columns;

                return CustomScrollView(
                  controller: _scroll,
                  key: const PageStorageKey<String>('view-library'),
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  slivers: [
                    // 顶栏常驻：滚上去之后大标题被它接管（IosPinnedListPage）。
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _TopBarDelegate(
                        collapse: _collapse,
                        dark: isDark,
                        tracking: tracking,
                        title: pageTitle,
                        editLabel: music
                            ? (_editingEntries ? '完成' : '编辑')
                            : null,
                        onEdit: music ? _toggleEditing : null,
                        accent: accent,
                      ),
                    ),
                    // iOS 原生橡皮筋下拉刷新：夹在钉住的顶栏与内容之间，
                    // 深色/浅色都由 Cupertino 自己画，换掉 Material 黑圈。
                    CupertinoSliverRefreshControl(onRefresh: _refresh),
                    // 大标题。MeiloX 的 headlineLarge 是 34/41 Bold，左对齐、
                    // 距顶栏 10dp（IosPinnedListPage 的 contentPadding top）。
                    // 滚动时按折叠进度淡出，避免与顶栏中心标题「重影」。
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        side,
                        10,
                        side,
                        MeiloSkin.gapTight,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: ValueListenableBuilder<double>(
                          valueListenable: _collapse,
                          builder: (context, p, _) => Opacity(
                            key: const ValueKey<String>('shelf-large-title'),
                            opacity: (1.0 - p * 1.45).clamp(0.0, 1.0),
                            child: IgnorePointer(
                              ignoring: p > 0.45,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Text(
                                      pageTitle,
                                      style: MeiloType.largeTitle(
                                        tracking,
                                      ).copyWith(color: MeiloSkin.text(isDark)),
                                    ),
                                  ),
                                  if (music)
                                    TextButton(
                                      key: const ValueKey<String>(
                                        'library-edit-btn',
                                      ),
                                      onPressed: _toggleEditing,
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: Text(
                                        _editingEntries ? '完成' : '编辑',
                                        style: MeiloType.body(tracking)
                                            .copyWith(
                                              fontWeight: FontWeight.w600,
                                              color: accent,
                                            ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    // 轨道 32dp / 内距 2dp / 指示胶囊 28dp 的真值在
                    // ui/surface.dart 的 SurfaceSegmented 里，这里不覆盖高度。
                    //
                    // 音乐模式不挂这个控件：歌库只有两段、且两段都短，分段控件
                    // 反而把「最近播放 + 我的收藏」压进一次点击里（MeiloX 的库页
                    // 也是两段平铺，见 LibraryMobileLayout.kt:178）。
                    if (!music)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(side, 0, side, 12),
                        sliver: SliverToBoxAdapter(
                          child: SurfaceSegmented(
                            labels: ['历史 ($historyCount)', '收藏 ($favCount)'],
                            selectedIndex: _subTab,
                            onSelected: _select,
                            dark: isDark,
                            selectedTextStyle: MeiloType.caption1(tracking)
                                .copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: MeiloSkin.text(isDark),
                                ),
                            unselectedTextStyle: MeiloType.caption1(tracking)
                                .copyWith(color: MeiloSkin.sub(isDark)),
                          ),
                        ),
                      ),

                    // 内容跟着淡入：换档时胶囊先滑过去，紧接着表浮上来。
                    SliverFadeTransition(
                      opacity: _fade,
                      sliver: SliverMainAxisGroup(
                        slivers: music
                            ? _musicSlivers(
                                isDark,
                                tracking,
                                side,
                                accent,
                                usable,
                              )
                            : _subTab == 0
                            ? _historySlivers(
                                isDark,
                                entries,
                                tracking,
                                accent,
                                side,
                              )
                            : _favoriteSlivers(
                                isDark,
                                tracking,
                                columns,
                                cardWidth,
                                side,
                                accent,
                              ),
                      ),
                    ),

                    // 底部安全留白：内容区 bottom padding 是 24
                    // （IosPinnedListPage），再叠底栏/迷你条的避让高度。
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height:
                            24 +
                            calculateBottomInset(
                              context,
                              hasActiveTrack: widget.state.hasActiveTrack,
                              measured: widget.state.bottomClusterHeight,
                            ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  // ── 历史：听过的书，最近在前 ───────────────────────────────────────────
  List<Widget> _historySlivers(
    bool isDark,
    List<HistoryEntry> entries,
    double tracking,
    Color accent,
    double side,
  ) {
    if (entries.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: _EmptyState(
            icon: AppIcons.history,
            title: '暂无收听历史',
            hint: '随便点开一本，听到哪儿都会记在这里',
            dark: isDark,
            tracking: tracking,
            accent: accent,
            onDiscover: widget.onOpenDiscover,
          ),
        ),
      ];
    }

    return [
      SliverList.builder(
        itemCount: entries.length,
        itemBuilder: (context, i) {
          final h = entries[i];
          final isCurrent = h.id == widget.state.bookId;
          final epTitle = isCurrent
              ? widget.state
                        .episode(h.id, widget.state.epIndex)
                        ?.displayTitle ??
                    '第${widget.state.epIndex}回'
              : '第${h.ep}回';
          final saved = widget.state.resumeOf(h.id);
          final secs = isCurrent
              ? widget.state.position.inSeconds
              : (saved?.seconds ?? 0);
          final timeSuffix = secs > 0
              ? ' · ${BookMeta.formatDuration(secs)}'
              : '';
          return _MediaRow(
            cover: h.cover,
            title: h.title.isEmpty ? '未命名' : h.title,
            subtitle: isCurrent
                ? '听到：$epTitle$timeSuffix'
                : '${h.artist} · 听到：$epTitle$timeSuffix',
            subtitleColor: isCurrent ? accent : MeiloSkin.sub(isDark),
            textColor: MeiloSkin.text(isDark),
            dark: isDark,
            tracking: tracking,
            side: side,
            showDivider: i != entries.length - 1,
            trailing: isCurrent
                ? _NowPlayingPill(
                    accent: accent,
                    tracking: tracking,
                    playing: widget.state.playing,
                  )
                : null,
            // 在听中的那本走续播，不能重开第一回（见 test/browse_interaction）。
            onTap: isCurrent
                ? (widget.onResumeCurrent ?? () {})
                : () => widget.onOpenHistory?.call(h.id, h.ep),
          );
        },
      ),
    ];
  }

  // ── 音乐模式：最近播放 + 我的收藏（都是单曲） ─────────────────────────
  /// 是不是一首歌：来源是任一音乐平台（网易云 / QQ / 酷狗 / 酷我音乐 / 咪咕）
  /// 就算，不再只认网易云；本地 id 的源前缀见 `remote_catalog.dart`。
  bool _isSong(String id) => isMusicBookId(id);

  /// 音乐库页只留四个入口：最近播放 / 我喜欢 / 我的歌单 / 我的收藏。
  ///
  /// 早先这四段是平铺的（每首歌一行）。2026-11-02 用户要求改成「点进去看」：
  /// 库页是一张目录，不是一份几百行的歌单。列表搬到
  /// `ui/music_library_page.dart`，这里只算计数与「能不能点」。
  ///
  /// 顺序按「离耳朵多远」排：最近播放（本机）→ 我喜欢 / 我的歌单（登录账号）
  /// → 我的收藏（App 内 ❤️ 的歌）。账号那两档取不到时行照样在，副标写清
  /// 原因 —— 没登录的用户看到的入口不该比之前少。
  ///
  /// 八行入口下面是两块封面：已置顶（3 列紧凑方卡，空时整块不画）与最近添加
  /// （2 列大封面，从未收藏/收听过音乐时同样不画）。
  /// 编辑态切换。进入编辑时重新读一次盘（多开页面之间的改动也能看到）。
  void _toggleEditing() {
    if (!_editingEntries) _loadLayout();
    HapticFeedback.selectionClick();
    setState(() => _editingEntries = !_editingEntries);
  }

  /// 勾选显隐。仅剩一项时 [LibraryLayoutStore.toggleVisibility] 会拒绝，
  /// 这时弹 toast 说明原因；否则立刻落盘。
  Future<void> _toggleEntry(String name) async {
    final allNames = [for (final k in MusicListKind.values) k.name];
    final next = LibraryLayoutStore.toggleVisibility(_layout, name, allNames);
    if (identical(next, _layout)) {
      showToast('至少保留一个入口');
      return;
    }
    setState(() => _layout = next);
    await LibraryLayoutStore.save(next);
  }

  /// 拖拽排序：ReorderableListView 回调的 newIndex 在 Flutter 里会自动
  /// 「越过已拖走行」修正，这里直接落到 store 的 reorder。
  Future<void> _reorderEntries(int oldIndex, int newIndex) async {
    final allNames = [for (final k in MusicListKind.values) k.name];
    final next = LibraryLayoutStore.reorder(
      _layout,
      oldIndex,
      newIndex,
      allNames,
    );
    if (identical(next, _layout)) return;
    setState(() => _layout = next);
    await LibraryLayoutStore.save(next);
  }

  /// 一键恢复默认显隐与顺序。
  Future<void> _resetEntriesLayout() async {
    await LibraryLayoutStore.reset();
    if (!mounted) return;
    setState(() => _layout = LibraryEntriesLayout.defaults);
  }

  List<Widget> _musicSlivers(
    bool isDark,
    double tracking,
    double side,
    Color accent,
    double usable,
  ) {
    // 最近播放统计全部历史：B 站 / 有声书 / 各平台歌曲都算，与二级页同源。
    final songs = widget.state.history.toList(growable: false);
    // 收藏分两档摆：书进「我的书库」（点开按断点续播），歌进「我的收藏」。
    // 同一颗星、同一份 favs，只是入口按内容类型分开 —— 书的行是「艺人 · 共 N 回」，
    // 歌的行是歌手，混在一页里两套口径都别扭。
    //
    // 计数只看收藏的 id：书库是运行时抓的，冷启动后是空的，按库过滤会让
    // 「明明收过」的这一行说「还没有收藏的书」。
    final favBooks = widget.state.favIds
        .where((id) => !_isSong(id))
        .toList(growable: false);
    final favSongs = widget.state.favIds.where(_isSong).toList(growable: false);
    // 收藏里的歌要有名字/封面才画得出卡片：库里没有就退回收藏快照。
    final favSongBooks = <BookAudio>[];
    for (final id in favSongs) {
      final b = widget.state.favBookOf(id);
      if (b != null) favSongBooks.add(b);
    }
    final mine = _mine;
    // 「正在同步」只认真正在拉接口的那一刻（[_loadingMine]）。
    //
    // `mine == null` 不等于「同步中」：账号盘还没读完的那几毫秒里它也是 null，
    // 那时既不知道用户登没登录、也没有任何请求在飞 —— 说「正在同步账号…」是
    // 假的，说「去登录」虽然可能不中，但下一次点就准了（代价最小的一档）。
    final syncing = _loadingMine;
    final loggedIn = mine != null && mine.isLoggedIn && mine.error == null;
    final liked = loggedIn ? mine.liked : const <MusicSong>[];
    final lists = loggedIn
        ? <MusicPlaylist>[...mine.playlists, ...(mine.subscribed)]
        : const <MusicPlaylist>[];

    // 四个入口照常铺开，空不空由点下去的那一句 toast 说 —— MeiloX 的资料库
    // 永远是这几行，不会因为「还没有歌」就把整页换成一段说明文字。
    // syncing 只影响「我喜欢 / 我的歌单」点下去是重试还是引导。

    final open = widget.onOpenMusicList;

    // 每种入口的「能不能点 / 点去哪儿」。布局只管显隐与顺序，行为仍在这里，
    // 空档由一句 toast 说话（不改入口数量），历史行为 100% 保留。
    final syncFailed = mine != null && mine.error != null;
    IconData iconOf(MusicListKind kind) => switch (kind) {
      MusicListKind.recent => AppIcons.history,
      MusicListKind.favoriteBooks => AppIcons.books,
      MusicListKind.liked => AppIcons.heartOutline,
      MusicListKind.playlists => AppIcons.playlistPlay,
      MusicListKind.favorites => AppIcons.favoriteFilled,
      MusicListKind.favoriteAlbums => AppIcons.album,
      MusicListKind.favoriteArtists => AppIcons.account,
      MusicListKind.favoritePlaylists => AppIcons.queue,
      MusicListKind.downloaded => AppIcons.download,
      MusicListKind.localMusic => AppIcons.folderMusic,
      MusicListKind.replay => AppIcons.sparkle,
    };
    VoidCallback? onTapOf(MusicListKind kind) => switch (kind) {
      // 空分类也直接进二级页：Apple Music 的资料库从不拿 Toast 拦人，
      // 空的时候进去看一张干净的引导空态，比弹一句「还没有」礼貌得多。
      MusicListKind.recent =>
        open == null
            ? null
            : () => open(const MusicListRequest(MusicListKind.recent)),
      MusicListKind.favoriteBooks =>
        favBooks.isEmpty
            ? () => showToast('还没有收藏的书')
            : () => open!(const MusicListRequest(MusicListKind.favoriteBooks)),
      MusicListKind.liked =>
        syncFailed
            ? () => _loadMine(force: true)
            // syncing 先判：正在拉接口时 `loggedIn` 必然是假，先判它就会把
            // 「正在同步」说成「去登录」，用户照着去设置里白找一趟。
            : syncing
            ? () => showToast('正在同步账号…')
            : !loggedIn
            ? () => showToast('在设置 → 账号 登录音乐账号')
            : open == null
            ? null
            : () => open(MusicListRequest(MusicListKind.liked, liked: liked)),
      MusicListKind.playlists =>
        open == null
            ? null
            : () =>
                  open(MusicListRequest(MusicListKind.playlists, lists: lists)),
      MusicListKind.favorites =>
        open == null
            ? null
            : () => open(const MusicListRequest(MusicListKind.favorites)),
      MusicListKind.favoriteAlbums =>
        open == null
            ? null
            : () => open(const MusicListRequest(MusicListKind.favoriteAlbums)),
      MusicListKind.favoriteArtists =>
        open == null
            ? null
            : () => open(const MusicListRequest(MusicListKind.favoriteArtists)),
      MusicListKind.favoritePlaylists =>
        open == null
            ? null
            : () =>
                  open(const MusicListRequest(MusicListKind.favoritePlaylists)),
      MusicListKind.downloaded =>
        open == null
            ? null
            : () => open(const MusicListRequest(MusicListKind.downloaded)),
      MusicListKind.localMusic =>
        open == null
            ? null
            : () => open(const MusicListRequest(MusicListKind.localMusic)),
      MusicListKind.replay =>
        open == null
            ? null
            : () => open(const MusicListRequest(MusicListKind.replay)),
    };

    final children = <Widget>[];
    if (_editingEntries) {
      // 编辑态：全部入口都列出来（含隐藏的），左侧勾选显隐、右侧抓手拖拽。
      final allKinds = _layout.resolveAllOrdered(MusicListKind.values);
      children.add(
        Padding(
          padding: EdgeInsets.fromLTRB(side, 4, side, 4),
          child: Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const ValueKey<String>('library-edit-reset'),
              onPressed: _resetEntriesLayout,
              child: Text(
                '恢复默认',
                style: MeiloType.footnote(tracking)
                    .copyWith(fontWeight: FontWeight.w600, color: accent),
              ),
            ),
          ),
        ),
      );
      children.add(
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: allKinds.length,
          onReorderItem: _reorderEntries,
          itemBuilder: (context, i) {
            final kind = allKinds[i];
            final visible = !_layout.hidden.contains(kind.name);
            return _LibraryEditRow(
              key: ValueKey<String>('library-edit-${kind.name}'),
              icon: iconOf(kind),
              title: kind.title,
              visible: visible,
              dark: isDark,
              tracking: tracking,
              side: side,
              accent: accent,
              index: i,
              toggleKey: ValueKey<String>('library-edit-toggle-${kind.name}'),
              onToggle: () => _toggleEntry(kind.name),
              showDivider: i != allKinds.length - 1,
            );
          },
        ),
      );
    } else {
      final kinds = _layout.resolveVisible(MusicListKind.values);
      for (var i = 0; i < kinds.length; i++) {
        final kind = kinds[i];
        children.add(
          _LibraryEntryRow(
            key: ValueKey<String>('library-entry-${kind.name}'),
            icon: iconOf(kind),
            title: kind.title,
            dark: isDark,
            tracking: tracking,
            side: side,
            accent: accent,
            showDivider: i != kinds.length - 1,
            onTap: onTapOf(kind),
          ),
        );
      }
    }

    // 八行入口之后才是封面区。两块都由数据自己决定画不画：
    // - 已置顶：一条都没钉过就整块消失（连标题也不留），不占位；
    // - 最近添加：从未收藏过专辑/歌手/歌单、也没收藏或收听过音乐单曲时，
    //   同样连标题都不画 —— 空标题比没有标题更像坏了。
    final recently = buildRecentlyAdded(
      library: _library,
      songs: favSongBooks,
      history: songs,
    );

    return [
      SliverToBoxAdapter(
        child: AnimatedSize(
          duration: Motion.of(context, const Duration(milliseconds: 200)),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
      if (_pins.isNotEmpty) ..._pinSlivers(isDark, tracking, side, usable),
      if (recently.isNotEmpty)
        ..._recentSlivers(isDark, tracking, side, usable, recently),
    ];
  }

  /// 「已置顶」：3 列紧凑方卡。3×2 = [LibraryPinsStore.maxPins] 正好两行，
  /// 下面「最近添加」的第一行仍留在首屏里。
  List<Widget> _pinSlivers(
    bool isDark,
    double tracking,
    double side,
    double usable,
  ) {
    const columns = 3;
    final width = math.max(0.0, (usable - _kGridGap * (columns - 1)) / columns);
    // 文字块高度必须跟着系统字号走：写死 41dp 时，把字体放大到 1.3× 之后
    // 标题+副标就顶出格子底部被裁掉。6 + 标题(18) + 副标(15) + 6 是全尺寸下的
    // 真值，这里按 [MediaQuery.textScalerOf] 逐段缩放。
    final ts = MediaQuery.textScalerOf(context);
    final textBlock = 6 + ts.scale(18) + ts.scale(15) + 6;
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(side, 24, side, 10),
        sliver: SliverToBoxAdapter(
          child: Text(
            '已置顶',
            key: const ValueKey<String>('library-pins-section'),
            style: MeiloType.title2(tracking)
                .copyWith(color: MeiloSkin.text(isDark)),
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: side),
        sliver: SliverGrid(
          key: const ValueKey<String>('library-pins-grid'),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: _kGridGap,
            mainAxisSpacing: 14,
            mainAxisExtent: width + textBlock,
          ),
          // 最多 6 项：整表一次建完，长按时卡片必然在树上（懒建会让它
          // 落在视口外，测试/无障碍都摸不到）。
          delegate: SliverChildListDelegate([
            for (final pin in _pins)
              _PinCard(
                key: ValueKey<String>('library-pin-${pin.key}'),
                pin: pin,
                width: width,
                dark: isDark,
                tracking: tracking,
                onTap: () => _openLibraryPin(pin),
                onLongPress: () => _togglePin(pin),
                isActive:
                    pin.kind == LibraryPinKind.song &&
                    pin.bookId.isNotEmpty &&
                    pin.bookId == widget.state.bookId,
                playing: widget.state.playing,
              ),
          ]),
        ),
      ),
    ];
  }

  /// 「最近添加」：Apple Music 那种 2 列大封面网格。
  List<Widget> _recentSlivers(
    bool isDark,
    double tracking,
    double side,
    double usable,
    List<LibraryPin> items,
  ) {
    const columns = 2;
    final width = math.max(0.0, (usable - _kGridGap * (columns - 1)) / columns);
    // 同 _pinSlivers：封面 1:1 之外那段文字高度按当前字号算，
    // 6 + 标题(20) + 副标(18) + 6 是全尺寸下的真值。
    final ts = MediaQuery.textScalerOf(context);
    final textBlock = 6 + ts.scale(20) + ts.scale(18) + 6;
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(side, 24, side, 10),
        sliver: SliverToBoxAdapter(
          child: Text(
            '最近添加',
            key: const ValueKey<String>('library-recent-section'),
            style: MeiloType.title2(tracking)
                .copyWith(color: MeiloSkin.text(isDark)),
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: side),
        sliver: SliverGrid(
          key: const ValueKey<String>('library-recent-grid'),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: _kGridGap,
            mainAxisSpacing: 16,
            // 封面 1:1 + 定高文字块：列数一变，比例算出来的高度会差出半个字。
            mainAxisExtent: width + textBlock,
          ),
          // 最多 20 项：一次建完，底部卡片也能直接被长按/点按（懒建时
          // 它落在视口之外，手势测试与无障碍都摸不到）。
          delegate: SliverChildListDelegate([
            for (final pin in items)
              _RecentCard(
                key: ValueKey<String>('library-recent-${pin.key}'),
                pin: pin,
                width: width,
                dark: isDark,
                tracking: tracking,
                onTap: () => _openLibraryPin(pin),
                onLongPress: () => _togglePin(pin),
                isActive:
                    pin.kind == LibraryPinKind.song &&
                    pin.bookId.isNotEmpty &&
                    pin.bookId == widget.state.bookId,
                playing: widget.state.playing,
              ),
          ]),
        ),
      ),
    ];
  }

  // ── 收藏：播放页点过 ❤️ 的书 ────────────────────────────────────────────
  List<Widget> _favoriteSlivers(
    bool isDark,
    double tracking,
    int columns,
    double cardWidth,
    double side,
    Color accent,
  ) {
    // 收藏是长期的，书库是运行时抓的 —— 两件事分开：「集表还没补回来」不该
    // 等于「收藏没了」。库里有就用库里的，库里没有就退回收藏快照
    // （[AppState.favBookOf]），补集表由 _hydrateFavorites 另行进行。
    //
    // 只留书：音乐模式收藏的歌不该以「书卡」的样子出现在书库里，否则同一份
    // 收藏在两边各长一种形态。歌的收藏在「音乐库 → 我的收藏」里看。
    final favList = <BookAudio>[];
    for (final id in widget.state.favIds) {
      if (_isSong(id)) continue;
      final b = widget.state.favBookOf(id);
      if (b != null) favList.add(b);
    }

    if (favList.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: _EmptyState(
            icon: AppIcons.heartOutline,
            title: '还没有收藏的书',
            hint: '在播放页点一下 ❤️，书就收在这里',
            dark: isDark,
            tracking: tracking,
            accent: accent,
            onDiscover: widget.onOpenDiscover,
          ),
        ),
      ];
    }

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(side, 2, side, 0),
        sliver: SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: _kGridGap,
            mainAxisSpacing: _kGridGap,
            // 用固定主轴高度而不是 childAspectRatio：封面 1:1 + 定高文字块，
            // 列数一变，比例算出来的高度会差出半个字。文字块高度按系统字号
            // 缩放（标题 22 + 副标 16 + 上下缝），1.3× 大字号下才不会被裁。
            mainAxisExtent:
                cardWidth +
                6 +
                MediaQuery.textScalerOf(context).scale(22) +
                MediaQuery.textScalerOf(context).scale(16) +
                4,
          ),
          delegate: SliverChildBuilderDelegate((context, i) {
            final b = favList[i];
            final resume = widget.state.resumeOf(b.id);
            final isCurrent = b.id == widget.state.bookId;
            return _GridCard(
              // 快照封面本身就是收藏时看到的那张图；只认 db 会让冷启动的
              // 收藏格变成灰块。
              cover: b.cover,
              title: b.title,
              artist: b.artist,
              episodeCount: widget.state.totalOf(b.id),
              progressEp: isCurrent ? widget.state.epIndex : resume?.ep,
              progressSeconds: isCurrent
                  ? widget.state.position.inSeconds
                  : resume?.seconds ?? 0,
              cardWidth: cardWidth,
              dark: isDark,
              tracking: tracking,
              onTap: () => widget.onOpenBook(b.id),
              isActive: isCurrent,
              playing: widget.state.playing,
            );
          }, childCount: favList.length),
        ),
      ),
    ];
  }
}

/// 折叠顶栏的代理：高度恒定，只有里面的进度在变，所以 shouldRebuild 只认
/// 配色/字间距 —— 每帧重建 delegate 会把整条 sliver 重排一次。
class _TopBarDelegate extends SliverPersistentHeaderDelegate {
  _TopBarDelegate({
    required this.collapse,
    required this.dark,
    required this.tracking,
    required this.title,
    this.editLabel,
    this.onEdit,
    required this.accent,
  });

  final ValueNotifier<double> collapse;
  final bool dark;
  final double tracking;

  /// 折叠后浮出来的中心标题：音乐模式是「音乐库」，听书模式是「书库」。
  final String title;

  /// 音乐模式的「编辑 / 完成」按钮；听书模式为 null（不画）。
  final String? editLabel;
  final VoidCallback? onEdit;
  final Color accent;

  @override
  double get minExtent => _kTopBarHeight;

  @override
  double get maxExtent => _kTopBarHeight;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return ValueListenableBuilder<double>(
      valueListenable: collapse,
      builder: (context, progress, _) => _TopBar(
        progress: progress,
        dark: dark,
        tracking: tracking,
        title: title,
        editLabel: editLabel,
        onEdit: onEdit,
        accent: accent,
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _TopBarDelegate old) =>
      old.collapse != collapse ||
      old.dark != dark ||
      old.tracking != tracking ||
      old.title != title ||
      old.editLabel != editLabel ||
      old.onEdit != onEdit ||
      old.accent != accent;
}

/// 滚起来才出现的顶栏：完全展开时什么都不画（大标题就是页头），
/// 折叠到 56dp 时 tint 走到半透明页色 + 真毛玻璃并浮出中心标题。
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.progress,
    required this.dark,
    required this.tracking,
    required this.title,
    this.editLabel,
    this.onEdit,
    required this.accent,
  });

  final double progress;
  final bool dark;
  final double tracking;
  final String title;
  final String? editLabel;
  final VoidCallback? onEdit;
  final Color accent;

  /// 固定的顶栏毛玻璃滤镜：不再按进度每帧新建 `ImageFilter.blur`（那会让
  /// 模糊管线随滚动逐像素重建）。渐显交给外层 [Opacity]。
  static final ui.ImageFilter _blur18 = ui.ImageFilter.blur(
    sigmaX: 18,
    sigmaY: 18,
  );

  @override
  Widget build(BuildContext context) {
    // tint 比进度先到位（1.6 倍提前量）：否则半透明阶段正文透上来，
    // 读起来像页头漏了块补丁。p≈0.63 之后就是实心页色。
    final tint = _kTopTint * (progress * 1.6).clamp(0.0, 1.0);
    // 中心标题在折叠过半后才淡入（.92 + .08p 的缩放同 IosPinnedListPage）。
    final titleAlpha = ((progress - 0.35) / 0.65).clamp(0.0, 1.0);
    // 骨架必须始终是满高（62dp）：pinned header 的 layoutExtent 由 delegate
    // 固定，子节点若在未滚动时缩成 0 高，渲染层会直接抛
    // 「layoutExtent exceeds paintExtent」。
    Widget background = ColoredBox(
      color: MeiloSkin.page(dark).withValues(alpha: tint),
    );
    if (tint > 0.005) {
      background = ClipRect(
        child: Opacity(
          // 渐显用外层透明度，滤镜本身恒为 18：管线只建一次。
          opacity: (tint / (_kTopTint)).clamp(0.0, 1.0),
          child: BackdropFilter(filter: _blur18, child: background),
        ),
      );
    }
    final bar = Stack(
      fit: StackFit.expand,
      children: [
        background,
        if (titleAlpha > 0.01 && title.isNotEmpty)
          Center(
            child: Transform.scale(
              scale: 0.92 + 0.08 * progress,
              child: Opacity(
                opacity: titleAlpha,
                child: Text(
                  title,
                  style: MeiloType.headline(tracking)
                      .copyWith(color: MeiloSkin.text(dark)),
                ),
              ),
            ),
          ),
        // 顶栏右侧「编辑 / 完成」：音乐模式才有，仅在大标题滚出（折叠过半）
        // 后才挂载，避免与大标题行那颗同 key 造成双按钮。
        if (editLabel != null && onEdit != null && progress > 0.5)
          Positioned(
            right: MeiloSkin.pagePad,
            top: 0,
            bottom: 0,
            child: Center(
              child: TextButton(
                key: const ValueKey<String>('library-edit-btn-collapsed'),
                onPressed: onEdit,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  editLabel!,
                  style: MeiloType.body(tracking)
                      .copyWith(fontWeight: FontWeight.w600, color: accent),
                ),
              ),
            ),
          ),
        // 底边发丝线跟着 tint 一起加深，压住滚动中的封面边缘。
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            height: IosKit.hairline,
            color: MeiloSkin.hairline(dark).withValues(alpha: progress),
          ),
        ),
      ],
    );
    return bar;
  }
}

/// 列表行（GlasmioListRow / LibraryMediaRow 的混合体）：封面 54 + 圆角 9，
/// 标题 17/22，副标 12/16，1dp 发丝线只从文字左缘画起。
class _MediaRow extends StatelessWidget {
  const _MediaRow({
    required this.cover,
    required this.title,
    required this.subtitle,
    required this.textColor,
    required this.subtitleColor,
    required this.dark,
    required this.tracking,
    required this.side,
    required this.onTap,
    this.trailing,
    this.showDivider = true,
  });

  final String cover;
  final String title;
  final String subtitle;
  final Color textColor;
  final Color subtitleColor;
  final bool dark;
  final double tracking;
  final double side;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      builder: (context, pressed) => ColoredBox(
        color: pressed ? pressHighlight(context) : Colors.transparent,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                side,
                _kRowPaddingV,
                side,
                _kRowPaddingV,
              ),
              child: Row(
                children: [
                  CoverArt(
                    url: cover,
                    size: _kRowCover,
                    radius: MeiloSkin.radiusRowCover,
                  ),
                  const SizedBox(width: _kRowGap),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeiloType.headline(tracking)
                              .copyWith(color: textColor),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeiloType.caption1(tracking)
                              .copyWith(color: subtitleColor),
                        ),
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: MeiloSkin.gapTight),
                    trailing!,
                  ],
                ],
              ),
            ),
            if (showDivider)
              Container(
                height: IosKit.hairline,
                margin: EdgeInsets.only(
                  left: side + _kRowCover + _kRowGap,
                  right: side,
                ),
                color: MeiloSkin.hairline(dark),
              ),
          ],
        ),
      ),
    );
  }
}

/// 「正在听」标记：强调色 12% 药丸 + 三根跳动条，只在当前在听那行出现。
class _NowPlayingPill extends StatelessWidget {
  const _NowPlayingPill({
    required this.accent,
    required this.tracking,
    required this.playing,
  });

  final Color accent;
  final double tracking;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          EqualizerBars(
            key: const ValueKey<String>('now-playing-pill-bars'),
            width: 14,
            height: 12,
            color: accent,
            active: playing,
          ),
          const SizedBox(width: 4),
          Text(
            '正在听',
            style: MeiloType.caption2(tracking)
                .copyWith(fontWeight: FontWeight.w600, color: accent),
          ),
        ],
      ),
    );
  }
}

/// 栅格卡（LibraryGridItem）：1:1 封面 + 圆角 10 + 右上角真实回数角标。
class _GridCard extends StatelessWidget {
  const _GridCard({
    required this.cover,
    required this.title,
    required this.artist,
    required this.episodeCount,
    this.progressEp,
    this.progressSeconds = 0,
    required this.cardWidth,
    required this.dark,
    required this.tracking,
    required this.onTap,
    required this.isActive,
    required this.playing,
  });

  final String cover;
  final String title;
  final String artist;
  final int episodeCount;

  /// 上次听到第几回；null = 没听过，不拿 0 冒充进度。
  final int? progressEp;
  final int progressSeconds;
  final double cardWidth;
  final bool dark;
  final double tracking;
  final VoidCallback onTap;

  /// 正在播放的书（与播放页同一本书）才会叠动态波形。
  final bool isActive;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    return AppleCardPressable(
      onTap: onTap,
      borderRadius: _kCoverRadius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: Stack(
              fit: StackFit.expand,
              children: [
                PlayingCoverOverlay(
                  isActive: isActive,
                  playing: playing,
                  borderRadius: _kCoverRadius,
                  child: CoverArt(
                    url: cover,
                    size: cardWidth,
                    radius: _kCoverRadius,
                    expand: true,
                  ),
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.62),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      progressEp == null ? '$episodeCount 回' : '第$progressEp回',
                      style: MeiloType.caption2(tracking)
                          .copyWith(color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeiloType.headline(tracking)
                .copyWith(color: MeiloSkin.text(dark)),
          ),
          Text(
            progressEp == null
                ? artist
                : '$artist · 听到第$progressEp回'
                      '${progressSeconds > 0 ? ' ${BookMeta.formatDuration(progressSeconds)}' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeiloType.caption1(tracking)
                .copyWith(color: MeiloSkin.sub(dark)),
          ),
        ],
      ),
    );
  }
}

/// 空态：图标 38 + 标题 + 一句说明 + 「去发现好书 ›」的出口。
class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.hint,
    required this.dark,
    required this.tracking,
    required this.accent,
    required this.onDiscover,
  });

  final IconData icon;
  final String title;
  final String hint;
  final bool dark;
  final double tracking;
  final Color accent;
  final VoidCallback onDiscover;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      child: Column(
        children: [
          Icon(icon, size: 38, color: MeiloSkin.faint(dark)),
          const SizedBox(height: 10),
          Text(
            title,
            style: MeiloType.style(
              size: MeiloSkin.body,
              lineHeight: 20,
              weight: FontWeight.w600,
              color: MeiloSkin.text(dark),
              tracking: tracking,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: MeiloType.footnote(tracking)
                .copyWith(color: MeiloSkin.sub(dark)),
          ),
          const SizedBox(height: 18),
          Pressable(
            onTap: onDiscover,
            builder: (context, pressed) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Text(
                '去发现好书 ›',
                style: MeiloType.footnote(tracking).copyWith(
                  fontWeight: FontWeight.w600,
                  color: pressed ? accent.withValues(alpha: 0.7) : accent,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 音乐库页上的一行入口：字形 + 标题 + 一句计数/原因 + 右侧箭头。
///
/// 行高与 [_SongRow] 对齐（66 = 封面 54 + 上下各 6）：库页从「歌行」换成
/// 库页四行入口之一。几何照 MeiloX 的 `GlasmioListRow`（`gui/IosLists.kt:100-181`）：
/// 行高 52、左右 16、`SfIcon(size = 23, tint = accent)` + 12 间距 + 标题
/// `body 17/22` 单行，末尾 disclosure 17，分隔线画在文字列顶部（左端因此
/// 自然内缩 23+12=35，与标题字左缘严格对齐）。
///
/// **只有一行字**：副标那种「在设置里登录 / 共 N 首」的说明不写在这里 ——
/// 数量属于二级页的事，去登录属于设置的事，点下去用 toast 说。
class _LibraryEntryRow extends StatelessWidget {
  const _LibraryEntryRow({
    super.key,
    required this.icon,
    required this.title,
    required this.dark,
    required this.tracking,
    required this.side,
    required this.accent,
    required this.onTap,
    this.showDivider = true,
  });

  final IconData icon;
  final String title;
  final bool dark;
  final double tracking;
  final double side;
  final Color accent;
  final VoidCallback? onTap;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      builder: (context, pressed) => ColoredBox(
        color: pressed ? pressHighlight(context) : Colors.transparent,
        child: Column(
          children: [
            SizedBox(
              height: _kEntryRowHeight,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: side),
                child: Row(
                  children: [
                    Icon(icon, size: _kEntryIcon, color: accent),
                    const SizedBox(width: _kEntryIconGap),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeiloType.body(tracking)
                            .copyWith(color: MeiloSkin.text(dark)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      AppIcons.chevronRight,
                      size: 17,
                      color: MeiloSkin.faint(dark),
                    ),
                  ],
                ),
              ),
            ),
            if (showDivider)
              Padding(
                padding: EdgeInsets.only(
                  left: side + _kEntryIcon + _kEntryIconGap,
                  right: side,
                ),
                // 必须给宽：Column 里给的是松约束，SizedBox 不带 child 时宽会算成 0，
                // 线就画不出来（之前四行之间看不到发丝线就是这个原因）。
                child: Container(
                  height: IosKit.hairline,
                  color: MeiloSkin.hairline(dark),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 编辑态的一行入口：左边勾选显隐、中间图标+标题、右边拖拽抓手（上移按钮兜底）。
class _LibraryEditRow extends StatelessWidget {
  const _LibraryEditRow({
    super.key,
    required this.icon,
    required this.title,
    required this.visible,
    required this.dark,
    required this.tracking,
    required this.side,
    required this.accent,
    required this.index,
    required this.toggleKey,
    required this.onToggle,
    this.showDivider = true,
  });

  final IconData icon;
  final String title;
  final bool visible;
  final bool dark;
  final double tracking;
  final double side;
  final Color accent;
  final int index;
  final ValueKey<String> toggleKey;
  final VoidCallback onToggle;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.transparent,
      child: Column(
        children: [
          SizedBox(
            height: _kEntryRowHeight,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: side),
              child: Row(
                children: [
                  Semantics(
                    button: true,
                    selected: visible,
                    child: GestureDetector(
                      key: toggleKey,
                      behavior: HitTestBehavior.opaque,
                      onTap: onToggle,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Icon(
                          visible
                              ? AppIcons.selectCircleFilled
                              : AppIcons.selectCircle,
                          size: 22,
                          color: visible ? accent : MeiloSkin.faint(dark),
                        ),
                      ),
                    ),
                  ),
                  Icon(
                    icon,
                    size: _kEntryIcon,
                    color: visible ? accent : MeiloSkin.faint(dark),
                  ),
                  const SizedBox(width: _kEntryIconGap),
                  Expanded(
                    child: Opacity(
                      opacity: visible ? 1 : 0.45,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeiloType.body(tracking)
                            .copyWith(color: MeiloSkin.text(dark)),
                      ),
                    ),
                  ),
                  ReorderableDragStartListener(
                    index: index,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 8,
                      ),
                      child: Icon(
                        AppIcons.dragHandle,
                        size: 20,
                        color: MeiloSkin.faint(dark),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (showDivider)
            Padding(
              padding: EdgeInsets.only(
                left: side + _kEntryIcon + _kEntryIconGap,
                right: side,
              ),
              child: Divider(
                height: IosKit.hairline,
                thickness: IosKit.hairline,
                color: MeiloSkin.hairline(dark),
              ),
            ),
        ],
      ),
    );
  }
}

/// 本地书 id 是不是一首音乐平台的单曲（`w123` / `n456` / `g…` …）。
///
/// 判据是本地 id 的源前缀（`remote_catalog.dart` 的 [RemoteBook.sourceOfLocalId]）
/// 能不能落到一个音乐平台上：有声书 / B 站 / 自建库的 id 都不带这些前缀。
/// 抽成顶层函数是为了让「最近添加」的数据装配能单独单测（不必先建一个 State）。
bool isMusicBookId(String id) =>
    // 本机曲目（导入的本地音乐 / 单曲下载）bookId 统一以 `local:` 开头，
    // 与在线平台单曲一样属于「我的收藏」，不能落进「我的书库」（Issue #10c）。
    id.startsWith('local:') ||
    MusicPlatform.tryOf(RemoteBook.sourceOfLocalId(id) ?? '') != null;

/// 「最近添加」最多摆这么多格：10 行 × 2 列，再往下就是无穷无尽的旧收藏了。
const int _kRecentlyAddedLimit = 20;

/// 「最近添加」的数据装配（纯函数，便于单测）。
///
/// 三份来源合并，顺序即「最近添加」的排序：
/// 1. 本地收藏夹（专辑 / 歌单 / 歌手）—— [LibraryStore] 新的收藏插在表头，
///    所以原序就是最新在前；
/// 2. App 内 ❤️ 的音乐单曲（[AppState.favIds]，同样是新收藏在前）；
/// 3. 收听历史里的音乐单曲（[AppState.history] 最近在前）。
///
/// 按唯一 key 去重：同一首歌既收藏又听过只留一格，同一张专辑收藏两次也只有
/// 一格。最多取 [limit] 格 —— 首页是「最近添加」，不是整个资料库。
List<LibraryPin> buildRecentlyAdded({
  required List<LibraryEntry> library,
  required List<BookAudio> songs,
  required List<HistoryEntry> history,
  int limit = _kRecentlyAddedLimit,
}) {
  final out = <LibraryPin>[];
  final seen = <String>{};
  void add(LibraryPin? pin) {
    if (pin == null || out.length >= limit) return;
    if (!seen.add(pin.key)) return;
    out.add(pin);
  }

  for (final e in library) {
    add(LibraryPin.ofEntry(e));
  }
  for (final b in songs) {
    add(
      LibraryPin.ofSong(
        bookId: b.id,
        title: b.title,
        subtitle: b.artist,
        cover: b.cover,
      ),
    );
  }
  for (final h in history) {
    // 历史里混着有声书 / B 站合集，只有音乐平台的单曲进这一格。
    if (!isMusicBookId(h.id)) continue;
    add(
      LibraryPin.ofSong(
        bookId: h.id,
        title: h.title,
        subtitle: h.artist,
        cover: h.cover,
      ),
    );
  }
  return out;
}

/// 「已置顶」的一格：1:1 封面 + 右上角图钉角标 + 一行标题（可带一行副标）。
///
/// 歌手用圆形封面（Apple Music 的艺人就是这样），其余用圆角方卡 —— 一眼就能
/// 分出「这是一个人」还是「这是一张专辑 / 一个歌单」。
class _PinCard extends StatelessWidget {
  const _PinCard({
    super.key,
    required this.pin,
    required this.width,
    required this.dark,
    required this.tracking,
    required this.onTap,
    required this.onLongPress,
    required this.isActive,
    required this.playing,
  });

  final LibraryPin pin;
  final double width;
  final bool dark;
  final double tracking;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// 单曲卡且正是当前播放曲目时才叠波形；非活跃卡片不建动画 ticker。
  final bool isActive;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final round = pin.kind == LibraryPinKind.artist;
    // 圆形头像只裁**封面本身**。早先这里把 width/2 传给了外层
    // AppleCardPressable —— 它的 ClipRRect 会把「头像 + 标题 + 副标」整列
    // 一起裁成圆，艺术家名字的下半截直接被切掉。外层一律用卡片圆角，
    // 圆形交给下面那个 ClipOval。
    Widget cover = round
        ? ClipOval(
            child: CoverArt(
              url: pin.cover,
              size: width,
              radius: width / 2,
              expand: true,
            ),
          )
        : CoverArt(
            url: pin.cover,
            size: width,
            radius: MeiloSkin.radiusCard,
            expand: true,
          );
    if (isActive) {
      cover = PlayingCoverOverlay(
        isActive: true,
        playing: playing,
        borderRadius: round ? width / 2 : MeiloSkin.radiusCard,
        child: cover,
      );
    }
    return AppleCardPressable(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: MeiloSkin.radiusCard,
      // 圆形头像卡按下时不叠方形压暗：那层色块会把圆形四角涂出来。
      enableDimOverlay: !round,
      child: Column(
        crossAxisAlignment: round
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: Stack(
              fit: StackFit.expand,
              children: [
                cover,
                Positioned(
                  top: 5,
                  right: 5,
                  child: Container(
                    width: 20,
                    height: 20,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: MeiloSkin.toastFill(dark),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      AppIcons.pinFilled,
                      size: 12,
                      color: MeiloSkin.toastInk(dark),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            pin.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            // Apple Music 的歌手卡：名字与副标居中排在圆头像下面。
            textAlign: round ? TextAlign.center : TextAlign.start,
            style: MeiloType.style(
              size: 13,
              lineHeight: 18,
              weight: FontWeight.w500,
              tracking: tracking,
              color: MeiloSkin.text(dark),
            ),
          ),
          if (pin.subtitle.isNotEmpty)
            Text(
              pin.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: round ? TextAlign.center : TextAlign.start,
              style: MeiloType.style(
                size: 11,
                lineHeight: 15,
                tracking: tracking,
                color: MeiloSkin.sub(dark),
              ),
            ),
        ],
      ),
    );
  }
}

/// 「最近添加」的一格：Apple Music 的经典双列大封面。
///
/// 1:1 封面 + 10dp 圆角 + 0.5dp 发丝边框（浅色底上白封面会与页底黏成一片，
/// 边框是唯一能把「这一格的边界」说清的东西），下面标题 15/Medium、副标
/// 13/次级灰，都只给一行。
class _RecentCard extends StatelessWidget {
  const _RecentCard({
    super.key,
    required this.pin,
    required this.width,
    required this.dark,
    required this.tracking,
    required this.onTap,
    required this.onLongPress,
    required this.isActive,
    required this.playing,
  });

  final LibraryPin pin;
  final double width;
  final bool dark;
  final double tracking;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// 单曲卡且正是当前播放曲目时才叠波形；非活跃卡片不建动画 ticker。
  final bool isActive;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final round = pin.kind == LibraryPinKind.artist;
    // 同 _PinCard：圆形只裁封面，别把下面的艺术家名字一起裁成圆。
    Widget cover = round
        ? ClipOval(
            child: CoverArt(
              url: pin.cover,
              size: width,
              radius: width / 2,
              expand: true,
              showBorder: true,
            ),
          )
        : CoverArt(
            url: pin.cover,
            size: width,
            radius: MeiloSkin.radiusCard,
            expand: true,
            // 一层发丝描边就够：不再叠一层外层 Border 容器。
            showBorder: true,
          );
    if (isActive) {
      cover = PlayingCoverOverlay(
        isActive: true,
        playing: playing,
        borderRadius: round ? width / 2 : MeiloSkin.radiusCard,
        child: cover,
      );
    }
    return AppleCardPressable(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: MeiloSkin.radiusCard,
      enableDimOverlay: !round,
      child: Column(
        crossAxisAlignment: round
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(aspectRatio: 1, child: cover),
          const SizedBox(height: 6),
          Text(
            pin.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: round ? TextAlign.center : TextAlign.start,
            style: MeiloType.style(
              size: 15,
              lineHeight: 20,
              weight: FontWeight.w500,
              tracking: tracking,
              color: MeiloSkin.text(dark),
            ),
          ),
          Text(
            pin.subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: round ? TextAlign.center : TextAlign.start,
            style: MeiloType.style(
              size: 13,
              lineHeight: 18,
              tracking: tracking,
              color: MeiloSkin.sub(dark),
            ),
          ),
        ],
      ),
    );
  }
}
